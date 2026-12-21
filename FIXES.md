# 修复说明（万象拼音防卡顿与稳定性加固）

本文档简要记录本仓库相对原始万象拼音（`wanxiang` v14.7.2）与小狼毫（Weasel `0.17.4`）所做的稳定性与性能优化。**未修改 `rime.dll` / `WeaselServer.exe` C++ 本体**，所有改进均通过 Lua 脚本重构与外部运维脚本实现，保留原有候选排序、词库与输入习惯。

---

## 一、核心问题与修复清单

| 问题现象 | 真实根因 | 修复方案 | 涉及文件 |
| :--- | :--- | :--- | :--- |
| 用一段时间后越打越卡，日志报错 `CURRENT points to a non-existent file` | 多窗口/多线程共用 `LevelDb` 时，原 Lua 在运行期反复 `close()` / 切换 `open_read_only()`，导致 LevelDB `MANIFEST`/`CURRENT` 竞态损坏 | 改为**单实例常驻池化**，`close()` 运行期安全空操作，移除 `open_read_only()` 模式切换；增加相对路径自愈与 30 秒错误熔断；为 `stats` 增加当日/累计内存写缓存 | `setting/lua/lib/userdb.lua`<br>`setting/lua/wanxiang/userdb.lua`<br>`setting/lua/input_statistics.lua`<br>`setting/lua/wanxiang/input_statistics.lua`<br>`setting/lua/super_tips.lua`<br>`setting/lua/super_replacer.lua` |
| 长时间开机后打字渐进变慢（单键 `120–150 ms`） | 后台短生命周期控制台任务持续在 `WeaselServer.exe` 内泄漏僵尸 `Engine`；所有引擎共用同一 `lua_State`，原代码按会话重复分配正则/词典/配置表；`rime.dll` 每按一键触发 **14 次全量 Lua GC** | 按 `schema_id` 跨会话共享只读配置、正则表、`ReverseDb`、`ReverseLookup`、`Projection`、`KeyEvent` 绑定与按键映射；`lua_processor` 延迟到首次真实按键再挂 `notifier`；移除热路径/析构中的 `collectgarbage('collect')` 与无界缓存 | `setting/lua/super_processor.lua`<br>`setting/lua/super_filter.lua`<br>`setting/lua/super_replacer.lua`<br>`setting/lua/super_lookup.lua`<br>`setting/lua/key_binder.lua`<br>`setting/lua/partial_commit.lua`<br>`setting/lua/super_tips.lua`<br>`setting/lua/super_comment_preedit.lua`<br>`setting/lua/super_english.lua`<br>`setting/lua/super_sequence.lua`<br>`setting/lua/shijian.lua` |
| ``Ctrl+` `` 切换到四叶草等方案后被后台自动切回万象 | `librime-lua` 的 `lua_filter` / `lua_translator` 在临时 Lua 协程上运行 `func()`；在协程内调用 `notifier:connect()` 会在协程 GC 后引发 C++ 析构崩溃（`0xc0000005`），服务重启后恢复 `user.yaml` 中旧方案 | 所有 `lua_filter` 与 `lua_translator` 统一在主线程 `init(env)` 中连接 `notifier` 与创建 `Memory`（仅 `lua_processor` 保留延迟连接） | `setting/lua/input_statistics.lua`<br>`setting/lua/auto_phrase.lua`<br>`setting/lua/super_lookup.lua`<br>`setting/lua/super_comment_preedit.lua`<br>`setting/lua/super_english.lua` |
| 部署编译偶发损坏库 / C++ 会话线程累积 | 部署时未停 `WeaselServer.exe` 导致并发写入；Weasel `0.17.4` 不会自动回收已退出控制台的 C++ 会话 | 部署脚本先 `/quit` 停服再编译重启；巡检脚本自动隔离损坏 `.userdb`，并在键鼠空闲 ≥5 分钟且线程数 >40 或运行时长 ≥18 小时时优雅重启回收 | `weasel/deploy-safe.ps1`<br>`weasel/repair-lua-db.ps1` |

---

## 二、兼容性说明

- **其他非万象方案（如四叶草拼音 `clover`）**：完全使用 Rime 原生 C++ 组件，不加载万象 Lua，功能与切换均正常。
- **万象 `wanxiang_pro` / `wanxiang_english`**：已包含 `userdb.lua`、`input_statistics.lua` 的 LevelDB 防损坏修复与 `weasel/` 运维脚本保护，可正常使用（注：第二轮跨会话配置共享优化主要针对标准版 `wanxiang` 使用的 `setting/lua/*.lua`）。

---

## 三、验证结果

- **Lua 语法检查**：修改涉及的全部 16 个 Lua 脚本均通过 `texlua` 语法校验。
- **GC 性能对比**：在模拟 302 个僵尸会话 + 5 个活跃窗口下，Lua 常驻堆由约 `11,900 KB` 降至 `694 KB`，单键 `14×` 全量 GC 耗时由 `76+ ms` 降至约 `1–2 ms`。
- **方案切换稳定性**：使用 `rime.dll` 实测连续打字并切换方案 15 次（`wanxiang` ↔ `clover` ↔ `wanxiang_pro`），零崩溃通过。
