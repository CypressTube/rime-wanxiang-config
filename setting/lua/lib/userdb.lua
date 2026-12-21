local META_KEY_PREFIX = "\001" .. "/"

-- 强引用缓存：避免 Lua GC 回收后反复重开 LevelDB，并供多窗口 Engine 安全共享底层句柄
local db_pool = {}
local broken_until = {}
local POOL_MAX = 32
local BROKEN_COOLDOWN_SEC = 30

local function resolve_userdb_dir(name)
  local rel = name .. ".userdb"
  if rel:match("^[A-Za-z]:[/\\]") or rel:sub(1, 2) == "\\\\" or rel:sub(1, 1) == "/" then
    return rel
  end
  local user_dir = rime_api and rime_api.get_user_data_dir and rime_api.get_user_data_dir() or ""
  if user_dir ~= "" then
    user_dir = user_dir:gsub("[/\\]+$", "")
    return user_dir .. "/" .. rel
  end
  return rel
end

-- LevelDB 损坏（CURRENT 为空或指向的 MANIFEST 不存在）时，进程内无法修复；
-- 使用真实的 Rime 用户目录定位并改名挪走，让 librime 自动重建。
local function heal_if_corrupt(name, db_class)
  if db_class ~= "userdb" then return false end
  local dir = resolve_userdb_dir(name)
  local f = io.open(dir .. "/CURRENT", "rb")
  if not f then return false end
  local manifest = f:read("*l")
  f:close()
  manifest = manifest and manifest:gsub("[\r\n]+$", "") or ""
  if manifest ~= "" then
    local m = io.open(dir .. "/" .. manifest, "rb")
    if m then
      m:close()
      return false
    end
  end
  local ok = os.rename(dir, dir .. ".corrupt-" .. tostring(os.time()))
  return ok == true
end

---@class WrappedUserDb: UserDb
---@field meta_query fun(self: self, prefix: string): DbAccessor
---@field meta_fetch fun(self: self, key: string): string|nil
---@field meta_update fun(self: self, key: string, value: string): boolean
---@field meta_erase fun(self: self, key: string): boolean
---@field query_with fun(self: self, prefix: string, handler: fun(key: string, value: string))
---@field empty fun(self: self, include_metafield?: boolean): boolean -- 清空数据库

-- 用于存放包装器对象的自定义方法
local extends = {}

function extends:loaded()
  return self._db ~= nil and self._db:loaded()
end

function extends:open()
  local real_db = self._db
  if real_db and real_db:loaded() then
    return true
  end

  local key = self._pool_key
  local now = os.time()
  local until_ts = broken_until[key]
  if until_ts and now < until_ts then
    return false
  end

  if heal_if_corrupt(self._db_name, self._db_class) then
    real_db = UserDb(self._db_name, self._db_class)
    db_pool[key] = real_db
    self._db = real_db
  end

  local ok = real_db and real_db:open() or false
  if ok then
    broken_until[key] = nil
    return true
  end

  if heal_if_corrupt(self._db_name, self._db_class) then
    real_db = UserDb(self._db_name, self._db_class)
    db_pool[key] = real_db
    self._db = real_db
    if real_db:open() then
      broken_until[key] = nil
      return true
    end
  end

  broken_until[key] = now + BROKEN_COOLDOWN_SEC
  return false
end

function extends:open_read_only()
  -- librime 的 LevelDb::OpenReadOnly 底层同样调用 leveldb::DB::Open（写 MANIFEST/LOCK），
  -- 统一复用 open() 单实例常驻，避免读写模式切换时 close+reopen 引发多线程竞态损坏。
  return self:open()
end

function extends:close()
  -- 池化实例被多个窗口 Engine 跨线程共享，运行期不主动关闭底层句柄；
  -- 进程退出或重新部署销毁 Lua 状态时由 C++ 析构函数统一安全关闭。
  return true
end

function extends:fetch(key)
  local real_db = self._db
  if not (real_db and real_db:loaded()) then return nil end
  return real_db:fetch(key)
end

function extends:update(key, value)
  local real_db = self._db
  if not (real_db and real_db:loaded()) then return false end
  return real_db:update(key, value)
end

function extends:erase(key)
  local real_db = self._db
  if not (real_db and real_db:loaded()) then return false end
  return real_db:erase(key)
end

function extends:query(prefix)
  local real_db = self._db
  if not (real_db and real_db:loaded()) then return nil end
  return real_db:query(prefix)
end

--- @param key string
--- @return string|nil
function extends:meta_fetch(key)
  return self:fetch(META_KEY_PREFIX .. key)
end

--- @param key string
--- @param value string
--- @return boolean
function extends:meta_update(key, value)
  return self:update(META_KEY_PREFIX .. key, value)
end

--- @param key string
--- @return boolean
function extends:meta_erase(key)
  return self:erase(META_KEY_PREFIX .. key)
end

--- @param prefix string
--- @return DbAccessor|nil
function extends:meta_query(prefix)
  return self:query(META_KEY_PREFIX .. prefix)
end

function extends:query_with(prefix, handler)
  local da = self:query(prefix)
  if da then
    for key, value in da:iter() do
      handler(key, value)
    end
  end
  da = nil
end

--- @param include_metafield boolean 是否也清理元数据。
function extends:empty(include_metafield)
  if not self:loaded() then return false end
  local keys = {}
  self:query_with("", function(key, _)
    local is_metafield = key:find(META_KEY_PREFIX, 1, true) == 1
    if include_metafield or not is_metafield then
      keys[#keys + 1] = key
    end
  end)
  for i = 1, #keys do
    if not self:erase(keys[i]) then
      return false
    end
  end
  return true
end

local mt = {
  __index = function(wrapper, key)
    -- 优先使用自定义方法
    if extends[key] then
      return extends[key]
    end

    -- 不是自定义方法，委托给真实的 UserDb 对象
    local real_db = wrapper._db
    local value = real_db[key]

    if type(value) == "function" then
      return function(_, ...)
        return value(real_db, ...)
      end
    end

    return value
  end,
}

local userdb = {}

--- @param db_name string
--- @param db_class "userdb" | "plain_userdb" | nil
--- @return WrappedUserDb
function userdb.UserDb(db_name, db_class)
  db_class = db_class or "userdb"
  local key = db_name .. "." .. db_class

  ---@type UserDb
  local db = db_pool[key]
  if not db then
    heal_if_corrupt(db_name, db_class)
    db = UserDb(db_name, db_class)
    local n = 0
    for _ in pairs(db_pool) do n = n + 1 end
    if n >= POOL_MAX then db_pool = {} end
    db_pool[key] = db
  end

  local wrapper = {
    _db = db,
    _pool_key = key,
    _db_name = db_name,
    _db_class = db_class,
  }

  return setmetatable(wrapper, mt)
end

function userdb.LevelDb(db_name)
  return userdb.UserDb(db_name, "userdb")
end

function userdb.TableDb(db_name)
  return userdb.UserDb(db_name, "plain_userdb")
end

return userdb
