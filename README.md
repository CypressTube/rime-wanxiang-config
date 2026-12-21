# Rime 小狼毫 + 万象拼音（定制防卡顿便携版）

本仓库整理自本地稳定运行的 Rime 环境，拆分为两个核心目录：

- `setting/`：Rime 用户配置与万象拼音方案（`wanxiang` v14.7.2 + 扩展词库 + 已修复长期运行卡顿与 LevelDB 竞态损坏的 Lua 模块）。
- `weasel/`：小狼毫（Weasel `0.17.4` / `librime 1.13.1`）安装与运行文件，含便携化部署与巡检脚本。

> 为保证仓库轻量与隐私安全，自动生成的编译缓存 `setting/build/`、个人打字词频 `*.userdb/` 以及超过 GitHub 100MB 限制的语法模型 `wanxiang-lts-zh-hans.gram`（~400MB）均已排除。

---

## 快速恢复 / 新机部署

1. 克隆仓库到任意目录（例如 `D:\Rime`）：
   ```powershell
   git clone <repo-url> D:\Rime
   cd D:\Rime
   ```
2. 一键初始化（新机首次安装加 `-InstallIME` 注册系统输入法，加 `-DownloadGram` 自动拉取官方 LTS 语法模型）：
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File .\setup.ps1 -InstallIME -DownloadGram
   ```
   > 若本地已有备份好的 `wanxiang-lts-zh-hans.gram`，直接复制到 `setting\wanxiang-lts-zh-hans.gram` 后运行 `.\setup.ps1` 即可。

---

## 已内置的稳定性与性能修复

1. **Lua LevelDB 单实例池化与防损坏保护**（`setting/lua/lib/userdb.lua`、`setting/lua/wanxiang/userdb.lua` 等）：
   - 统一读写单实例池化，消除跨窗口关闭/重开导致的 LevelDB `CURRENT`/`MANIFEST` 竞态损坏，内置相对路径自愈与 30 秒熔断冷却。
2. **共享 `lua_State` 零膨胀与按键 GC 减负**（`setting/lua/super_*.lua`、`key_binder.lua` 等）：
   - 按 `schema_id` 跨会话共享正则表、`ReverseDb`、`ReverseLookup`、`Projection` 与规则配置，消除后台僵尸会话引发的全量 Lua GC 卡顿；
   - `lua_processor` 延迟到首次真实按键再挂载 `notifier`，`lua_filter` / `lua_translator` 在主线程 `init(env)` 中安全绑定，避免协程生命周期崩溃。
3. **运维脚本（`weasel/`）**：
   - `weasel\deploy-safe.ps1`：先优雅停止服务落盘、再编译部署并重启。
   - `weasel\repair-lua-db.ps1`：巡检隔离损坏的 Lua `.userdb`，并在键鼠空闲（≥5 分钟）且会话/线程累积较多时优雅重启 `WeaselServer.exe` 回收内存。

> 详细修复对照表与验证结果见：[FIXES.md](./FIXES.md)
