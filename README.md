# DSH tray restart — 托盘一键重启

[English](./README.en.md) | **简体中文**

给 DeepSeek Harness 桌面版（Windows）的系统托盘右键菜单加上一个 **重启**。

原本托盘里只有两项，要重启只能「退出」再手动打开：

```
打开 DeepSeek Harness
────────────
退出 DeepSeek Harness
```

装完之后变成三项，重启就夹在打开和退出之间：

```
打开 DeepSeek Harness
重启 DeepSeek Harness
────────────
退出 DeepSeek Harness
```

用词、分组、分隔线都跟应用自身其他菜单保持一致（「重启」这项复用了应用自身的重启路径，不是另起一套）。

## 附带的一项：守夜（空闲后关机）

托盘菜单里还会多一项 **守夜：空闲后关机**：

```
打开 DeepSeek Harness
重启 DeepSeek Harness
守夜：空闲后关机
────────────
退出 DeepSeek Harness
```

点它会启动同目录下的 `nightwatch.ps1`。那是个**一次性**的看护进程，用于「挂着几个长任务，跑完自己关机，人先去睡」这种场景：

- 所有 DSH 会话的 transcript 静默满 **5 分钟**，且没有工具调用在跑 → 判定跑完了
- 同时要求键盘鼠标已 **15 分钟**没动 → 确认人真的走了
- 两个条件都满足，执行 `shutdown /s /f /t 120`，留下 **2 分钟**反悔窗口
- **8 小时**还没等到空闲就放弃，**不关机**
- 不注册计划任务、不写注册表、不加启动项 —— 关机后什么都不留，下次开机不受影响

判定「跑完了」看的是会话 transcript 的最后写入时间（`~/.dsh/sessions/**/session.v4.jsonl*`，每个模型步骤和每次工具结果都会重写它），而不是子进程是否存在 —— 后者在两次模型步骤之间本来就不存在，用它判定会把活跃会话误当成空闲。

不想用菜单也可以直接双击仓库里的三个 `.cmd`：

| 文件 | 作用 |
| --- | --- |
| `nightwatch-start.cmd` | 开始守夜 |
| `nightwatch-status.cmd` | 看当前判定（忙碌 / 空闲） |
| `nightwatch-cancel.cmd` | 取消守夜并中止关机倒计时 |

`nightwatch.ps1` 支持这些参数，默认值即上面的行为：

```powershell
-QuietMinutes 5        # 会话静默多久算跑完
-UserIdleMinutes 15    # 键鼠空闲多久算人走了
-Grace 120             # 关机前的反悔窗口（秒）
-MaxHours 8            # 最长守候，超时放弃且不关机
-DryRun                # 只记日志，不真的关机
-Status                # 打印一次判定结果就退出
-Cancel                # 停止正在运行的守夜
```

脚本按下面的顺序查找，第一个存在的生效；想放别处就用 `DSH_NIGHTWATCH_SCRIPT` 环境变量指定：

1. `$env:DSH_NIGHTWATCH_SCRIPT`
2. `%USERPROFILE%\Documents\deepseek-harness\default-workspace\dsh-tray-restart\nightwatch.ps1`
3. `%USERPROFILE%\Documents\deepseek-harness\default-workspace\nightwatch.ps1`
4. `%USERPROFILE%\nightwatch.ps1`

找不到脚本时不会静默失败，会弹一条「Night watch not started」通知说明原因。

## 为什么不是一个普通插件

DSH 的插件系统（`cordis.patch.yml`）只能组合**后端服务**，而托盘图标是 Electron **主进程**里的 `DesktopTray` 类创建的，插件 API 够不到它。所以这里只能直接改主进程文件。

具体改的是 `resources/app.asar` 里的 `lib/main.js`，一共四处改动：

| 位置 | 改动 |
| --- | --- |
| 中文词典 | 新增 `restartTrayApplication: "重启 DeepSeek Harness"` |
| 英文词典 | 新增 `restartTrayApplication: "Restart DeepSeek Harness"` |
| 托盘构造 | 注册 `restart` 动作 |
| 托盘菜单 | 在「打开」和「退出」之间插入菜单项 |

新词典键是**单独加的**，没有复用已有的 `restartApplication`（那是崩溃恢复对话框的按钮文案），避免顺带改掉别的界面的文字。

## 安装

需要 Node.js 18+。

**Windows 上推荐用安装脚本**——它会自动处理「应用正在运行导致文件被锁」的问题：

```bat
git clone https://github.com/kyf778/dsh-tray-restart.git
cd dsh-tray-restart
install.cmd
```

脚本发现 Harness 在运行时会先问你要不要关掉它，打完补丁再问要不要帮你重新打开。

**或者直接用 Node 命令**（需自行先完全退出 Harness）：

```bash
node index.js apply
```

> Windows 在 Harness 运行时**锁住** `resources/app.asar`，所以必须先退出应用（托盘右键 → 退出）再打补丁，否则写不进去。脚本会检测并提示这一点。

看到 `Patched lib/main.js` 后重新打开 DeepSeek Harness，右键托盘图标即可看到「重启 DeepSeek Harness」。

如果应用装在非默认位置：

```bat
install.cmd -Asar "D:\path\to\app.asar"
node index.js apply --asar "D:\path\to\app.asar"   # 或设环境变量 DSH_ASAR
```

支持的命令：

| 命令 | 作用 |
| --- | --- |
| `install.cmd` | 一键安装（自动关闭/重开 Harness） |
| `uninstall.cmd` | 一键还原 |
| `node index.js status` | 查看补丁状态、当前版本、备份属于哪个版本 |
| `node index.js diag` | 导出排查信息：版本、状态、四处锚点各命中几次 |
| `node index.js apply` | 打补丁（先自动备份，可重复执行） |
| `node index.js restore` | 从备份还原成原版（跨版本时默认拒绝） |
| `node index.js restore --force` | 明知版本不符也强行还原 |
| `node index.js verify` | 重新校验 asar 内每个文件的完整性 |

> 如果 PowerShell 提示脚本未签名，那是 Windows 的默认执行策略所致；`install.cmd` / `uninstall.cmd` 已经带上了 `-ExecutionPolicy Bypass`，用它们就不会遇到这个问题。

## 安全性

改的是应用安装目录里的二进制包，所以做了这些防护：

- **先备份再动手**。第一次 `apply` 会把原 `app.asar` 存成 `app.asar.dsh-tray-restart.bak`，`restore` 能一键还原成逐字节一致的原文。
- **备份属于哪个版本，会记下来**。备份旁边有个 `app.asar.dsh-tray-restart.json`，记着备份对应的应用版本和备份自身的 SHA-256。应用升级后，旧备份自动作废并重建——否则 `restore` 会把新版本悄悄换回旧版本。
- **跨版本还原会被拒绝**。`restore` 发现备份的版本和当前安装不一致时会停下，要你显式加 `--force`。
- **备份损坏不会写回**。还原前先比对 SHA-256，对不上就拒绝，绝不拿一个坏文件覆盖还能用的安装。
- **只改一个文件**。重写时其余一万多个文件原样复制，只替换 `lib/main.js`；测试里逐文件比对哈希来验证这一点。
- **锚点必须唯一**。四处改动的匹配串各自只允许出现一次，任何一处对不上就立刻中止、**不写盘**。DSH 升级后如果这段代码变了，脚本会拒绝执行而不是把文件改坏。
- **缩进变了不算变**。匹配串先逐字比对；落空时再用忽略行首缩进的等价匹配重试一次——官方打包器确实会在版本之间重新缩进整块词典（0.2.2-rc.1 就把中文词典从 1 个 tab 改成了 2 个）。重试后仍找不到唯一位置才中止。
- **重算完整性**。asar 里每个文件都带 `integrity` 记录，脚本改完之后会重新计算。
- **幂等**。已打过补丁会直接提示，不会重复插入。

验证过的环境：

| DeepSeek Harness | 结果 |
| --- | --- |
| **0.2.2-rc.3** | 四处锚点唯一命中，全套 63 项测试通过，补丁已实际应用并验证 |
| **0.2.2-rc.1** | 中文词典整体缩进改为两个 tab（英文仍是一个）；补丁为此加入缩进无关回退，四处锚点唯一命中，全套测试通过 |
| **0.2.1-rc.5** | 四处锚点唯一命中，全套测试通过（`lib/main.js` 的托盘代码与 rc.3 一致） |
| **0.2.1-rc.3** | 四处锚点唯一命中，全套测试通过 |
| **0.2.0-rc.2**（应用版本 44.0.0，`dshBuildCommit` `04f392c`） | 最初开发与验证的版本 |

## 升级 DeepSeek Harness 之后

应用升级会**整体替换** `resources/` 目录：补丁随之失效，连旧的 `app.asar.dsh-tray-restart.bak` 一起被清掉。

**当前选择：手动**。升级后重新跑一次 `install.cmd`（或 `node index.js apply`）。等 DSH 完全退出再跑，运行期间 `app.asar` 被锁住。

```bat
node index.js status    :: 先看现在是什么状态
install.cmd             :: 需要时会先请 DSH 退出，打完再问要不要拉起来
```

### 两种安装形态都支持

从 2026-11-27 起，工具同时认两种布局：

| 布局 | 目标 | 说明 |
|---|---|---|
| packed | `resources/app.asar` | 官方安装的常态 |
| unpacked | `resources/app/lib/main.js` | 归档被就地展开时；`dsh-purge` 就会这么做，把原文件改名成 `app.asar.purge-disabled` 再解出 `app/` |

两者都在时**优先 packed**——因为 Electron 只在 `app.asar` 不存在时才读 `resources/app`，所以归档才是活的。

`status` / `diag` 的第一行会打印 `layout`，一眼能看出当前是哪种：

```
layout : unpacked (resources/app)
target : C:\Users\<you>\AppData\Local\Programs\DeepSeek Harness\resources\app
version: 0.2.2-rc.5
state  : applied
```

差别只在于备份什么：packed 备份整个 `app.asar`，unpacked 只备份 `lib/main.js` 那一个文件。`verify` 在 unpacked 下没有归档头可校验，会直接说明并跳过。

> **2026-11-23：自动修复已停用。** 用户要求去掉常驻后台进程，所以 Startup 自启、`dsh-tray-watch` 与 `dsh-tray-autopatch-tick` 计划任务都已移除，`autopatch/` 下的脚本全部移进 `autopatch/disabled/` 存档（连同启动快捷方式的备份）。下面这节保留原样，是这套机制的设计说明；想重新启用就照它的「安装」步骤做，脚本都在 `disabled/` 里。
>
> 停用后**没有常驻进程**，代价只是升级后要手动补一次。

### 自动修复（autopatch）—— 已停用，设计说明保留

> 脚本已移入 `autopatch/disabled/`。以下内容描述它原本如何工作、为什么那样设计，供重新启用时参考。

`autopatch/` 目录里原本有三个脚本，配合使用：

| 文件 | 作用 |
| --- | --- |
| `dsh-tray-autopatch.vbs` | 启动器。在登录时启动下面两个 |
| `dsh-tray-watch.vbs` | **看护进程**。每 90 秒比对 `app.asar` 的 size+mtime |
| `dsh-tray-autopatch.cmd` | 修复步骤。判断状态并按需打补丁 |
| `dsh-tray-tick.vbs` | 计划任务用的静默包装：复活看护进程 + 按需触发修复，不弹窗 |

**它解决的是什么问题**：早先只有「登录时检查一次」的自愈，所以**升级发生在会话中途就永远等不到修复**——2026-11-14/15 那次 rc.2 → rc.3 就因此挂了 26 小时，直到用户重新登录。

看护进程把这个窗口补上了：

- 它记住上次成功打补丁后的 `app.asar` 指纹（`autopatch/watch-state.txt`）
- 指纹变了说明文件被升级替换了，于是触发修复
- **只在 DSH 关闭时动手**——`app.asar` 在应用运行期间被锁定，而且没人希望它背着你杀进程
- 修复失败不会记录指纹，下一轮继续重试

代价很小：没变化时每轮只做两次文件 stat；有变化才真正跑 `node index.js`。

**安装**：把 `autopatch/dsh-tray-autopatch.vbs` 的**快捷方式**放进启动文件夹（`Win+R` → `shell:startup`）。脚本用自身位置推导路径，仓库放在哪都行，不用改任何东西。

> ⚠️ **必须是快捷方式，不能是副本。** 启动器从 `WScript.ScriptFullName` 推导仓库位置：如果被拷进启动文件夹的是 vbs 文件本身，它会以为仓库就在启动文件夹里，于是 `dsh-tray-watch.vbs` 和 `dsh-tray-autopatch.cmd` 两个配套脚本都「不存在」，两个 `If FileExists` 都落空，登录时空转一次就静默退出——看上去装了，实际一次也没跑过。快捷方式启动时 `ScriptFullName` 是仓库里的真实路径，才走得通。
>
> 用计划任务也可以（登录触发 + 每 15 分钟一次幂等检查），见文末「2026-11-19 加固」。

**自检**：`autopatch/watch-debug.log` 只在**有事件**时记一行（建立基线、发现指纹变化、触发修复）。没有任何新增行不能说明它没在跑——正常情况下它本来就无事可记。

判断它活着看两处：

- `Get-CimInstance Win32_Process -Filter "Name='wscript.exe'"` 应该有一个，命令行指向 `dsh-tray-watch.vbs`
- `%TEMP%\dsh-tray-watch.lock\heartbeat` 的修改时间应该在一分半以内

**退出码约定**（`autopatch.cmd`，看护进程依赖它）：

| 码 | 含义 |
| --- | --- |
| 0 | 已打补丁 / 刚打好 |
| 2 | 仓库路径不对，装错了 |
| 3 | DSH 正在运行，稍后重试 |
| 4 | 补丁处于 partial，需人工处理，不再重试 |

如果升级没有清掉备份（比如手动覆盖安装），`apply` 也会发现备份记录的版本和当前版本对不上，自动重建备份再打补丁，不会留下一个会误导 `restore` 的旧文件。

因为锚点机制的存在，如果新版本的 `lib/main.js` 结构变了，脚本会安全地中止并提示你，不会写坏文件——这时到仓库提个 issue 说明版本号即可。`node index.js status` 会打印当前版本、补丁状态和备份属于哪个版本，排查时先跑它。

### 2026-11-19 加固：为什么"自动修复"之前其实从没跑起来

症状是「每次更新完都得手动重打」。查下来是三个叠在一起的问题，**每一个单独出现都足以让自愈静默失效**：

1. **启动文件夹里放的是 vbs 副本，不是快捷方式。** 启动器从自身路径推导仓库位置，于是配套的 `dsh-tray-watch.vbs` / `dsh-tray-autopatch.cmd` 都找不到，登录时空转退出。证据：`watch-state.txt` 和日志都停在 2026-11-15，之后再无记录。
2. **看护进程的探测在 `wscript` 宿主下恒为假。** 原来用 `WScript.Shell.Exec(...).StdOut.ReadAll()` 取 `node index.js diag` 的输出，在 GUI 宿主下会拿到空串且不报错，于是 `PatchApplied()` 永远是 False：既不会记录基线，也判不出"已修好"，看护进程纯粹在空转。
3. **修好第 2 点之后还有一层：`cmd /c "prog" args > out` 的引号。** cmd 剥掉外层引号时会连带吃掉重定向，子进程根本没跑（`Run` 返回非 0、输出文件不存在）。整条命令必须自己再包一层引号：`cmd /c ""prog" args > out 2>&1"`。

对应改动：

| 文件 | 改动 |
| --- | --- |
| `autopatch/dsh-tray-watch.vbs` | 两个探测改走 `Run(..., True)` + 临时文件；修正外层引号；事件发生时往 `watch-debug.log` 记一行；2026-11-20 加单实例锁 |
| `autopatch/dsh-tray-probe.cmd` | 新增。把 `"C:\Program Files\nodejs\node.exe"` 这种带空格的路径关在自己的批处理里，VBS 端不再拼引号 |
| `index.js`（`diag`） | 已打补丁时不再把被消费掉的锚点标成 `expected 1`——那行提示每次都让人误判"又坏了" |
| `test/probe-runcapture.vbs`、`test/probe-patchapplied.vbs` | 新增。把上面两个宿主/引号问题固化成可复现的检查 |
| 启动方式 | 登录自启改成指向仓库的**快捷方式**；另注册计划任务 `dsh-tray-watch`（登录拉起看护进程）与 `dsh-tray-autopatch-tick`（每 15 分钟一次幂等兜底，DSH 在跑就自动放弃） |

### 2026-11-20 加固：定时任务不许弹黑框

`dsh-tray-autopatch-tick` 一开始直接把 `cmd.exe /c autopatch.cmd` 当作任务动作，而且 `LogonType=Interactive`。`cmd.exe` 无论内容多短都会先分配一个控制台，于是**每 15 分钟在你桌面上闪一个黑框**——任务本身 749 ms 就退出了，什么也没干（`rc=3`，DSH 在跑）。

`Settings.Hidden = True` 解决不了这个：那个标志藏的是**任务**，不是子进程的控制台。

改成任务动作指向 `autopatch/dsh-tray-tick.vbs`，由它用 `WScript.Shell.Run(..., 0, True)` 隐藏启动批处理。验证方式：手动触发任务，确认日志有新增行（说明真的跑了）且运行期间**没有任何新的 `conhost.exe`**（说明没有控制台）。

> 顺带一提：看护进程（`dsh-tray-watch`，每 90 秒）本来就比这个兜底快 10 倍，而且有登录自启 + 计划任务双重保险。tick 纯属冗余兜底，作用只是「万一看护进程死了也不至于一直不修」，所以它安静就是它最大的价值。

验证方式：把 `watch-state.txt` 改成一个假指纹，90 秒内 `watch-debug.log` 应出现 `changed: ... dshRunning=True`，且 `app.asar` 的 mtime 不变——说明"检测到了、但不敢在应用运行时动手"这条路径是通的。真正的修复会在你退出 DSH 后的下一轮发生。

### 2026-11-20 加固（二）：单实例锁与启动渠道去重

**问题**：登录时有两个渠道都在拉看护进程——启动文件夹的快捷方式，和 `dsh-tray-watch` 计划任务。于是**每次登录必然跑两个 watcher**，两天内手动清理过两次。

两个实例的危害不只是浪费：它们交替读写 `watch-state.txt`，一个写下的基线另一个不知道；升级替换 `app.asar` 之后，谁最后写谁说了算，可能双双认为"已处理过"而跳过修复——自愈就在最需要它的时候哑了。

**修法**：

| 改动 | 说明 |
|---|---|
| 看护进程加单实例锁 | `%TEMP%\dsh-tray-watch.lock` 目录，靠 `CreateFolder` 的原子性抢锁；抢不到就静默退出 |
| 心跳续期 | 锁目录里放 `heartbeat` 文件，每轮重写；超过 300 秒没续期视为崩溃遗留，由下一个实例清掉 |
| 删除 `dsh-tray-watch` 计划任务 | 保留启动文件夹快捷方式（它拉 watcher 的同时还做一次立即检查，功能更全） |
| tick 周期 15 分钟 → 1 小时 | 真正的兜底不需要那么勤 |

**为什么心跳是文件而不是目录 mtime**：VBScript 里 `Folder.DateLastModified` 是只读的，赋值会**静默失败**。第一版就踩了这个坑——锁目录的 mtime 停在创建时刻三分钟不动，看护进程照样跑得欢，而另一个实例会在 300 秒后把它当陈旧锁抢走，双实例原样复现。改成独立心跳文件后实测正常续期（16:40:52 → 16:42:22）。

### 2026-11-23 加固（三）：锁能比进程活得久

**症状**：插件更新完顺手一看，watcher 进程数是 0，心跳停在 2.5 小时前。

**成因**：系统在 20:11:28 重启，锁文件还在，里面的心跳是 20:09:47。登录时 Startup 拉起新实例，它看到心跳只停了约 2 分钟——**远没到 300 秒的陈旧阈值**——于是判定"另一个 watcher 还活着"，自己退出。而除 Startup 以外没有任何东西会再启动 watcher，所以它一直死到被人发现。

**教训**：锁可以活得比它的主人久，**光看时间流逝分不清"刚刚崩了"和"机器刚重启"**。

**修法两条，缺一不可**：

1. **锁里记 pid，认尸不认时间**（`dsh-tray-watch.vbs`）。抢锁前先查锁里记的 pid 是不是一个**活着的、命令行指向本脚本的** wscript 进程。不是 → 这是尸体，立刻删锁接管，不等超时。心跳降级为第二道防线，专治"pid 被无关进程复用 + 真 watcher 卡死"。命令行也要匹配，否则复用的 pid 会让锁永远收不回来。
2. **tick 兼职复活**（`dsh-tray-tick.vbs`）。它每小时跑一次，现在第一件事是查 watcher 在不在，不在就静默拉起来。这样"没人会再启动它"这个死角也补上了——原来 tick 只负责重打补丁，watcher 死了它也不管。

**验证**：

| 场景 | 预期 | 实测 |
|---|---|---|
| 杀进程但留新鲜心跳（等价重启后） | 新实例立即接管 | 80752 → 84772，成功 |
| 活着的 watcher 持锁时再启动一个 | 第二个自行退出 | 数量仍为 1，pid 未变 |
| watcher 被杀后跑 tick | tick 把它拉回来 | 0 → 1 |
| watcher 活着时跑 tick | 不重复拉起 | PID 不变 |
| tick 运行期间 | 不产生控制台 | 新增 conhost 0 |

> 顺带说明 tick 的定位变化：它原来只是"15 分钟一次的重打检查"，现在多了"守夜人"的职责。这也是为什么它值得留在 1 小时一轮——纯检查可以更稀，但守夜太稀就没意义了。

## 测试

```bash
node test/run-tests.cjs
```

测试全在临时目录里对 `app.asar` 的**副本**进行，不会碰你装好的应用。覆盖 63 项检查：头部字节往返、Pickle 对齐不变量、补丁前后逐文件哈希比对、完整性、语法、托盘菜单行为（含「关闭中点击不响应」的竞态防护）、幂等、还原逐字节一致、锚点失配时的安全中止、备份的版本戳（跨版本还原被拒、过期备份自动重建、损坏备份拒绝写回、旧的无版本备份只在内容一致时被接纳），以及词典被重新缩进的版本照样能打上补丁。

找不到 `app.asar` 时会输出 SKIP 而不是失败。

## 卸载

```bat
uninstall.cmd
```

或先退出 Harness，再手动还原：

```bash
node index.js restore
```

如果备份是升级前那个版本，`restore` 会拒绝执行（避免把应用换回旧版本）。确认要用旧备份时加 `--force`：

```bash
node index.js restore --force
```

然后删掉仓库目录即可。

## 兼容性

- 只在 **Windows** 上有效。托盘的 `DesktopTray` 类本身就是在 `process.platform === "win32"` 分支里构造的，macOS / Linux 没有这个菜单。
- 只在桌面版（Electron）上有效，`dsh web` 没有托盘。

## 作者的话

每次想重启都得先退出、再满桌面找图标点开，实在烦。既然官方菜单里「重启」的文案和逻辑都是现成的，那不如直接把它挪到托盘里。

祝你用得顺手，顺手的话右上角点个 Star。

## License

MIT
