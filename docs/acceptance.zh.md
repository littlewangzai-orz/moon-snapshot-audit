# 本地验收记录

2026-12-27，北京时间。Linux x86-64，WSL2 内核 6.6.114.1，GCC 13.3.0，Python 3.12.3。以下保留首次本地验收时的环境和结果。

**发布准备**　[公开仓库](https://github.com/littlewangzai-orz/moon-snapshot-audit) 的[首次远端 CI](https://github.com/littlewangzai-orz/moon-snapshot-audit/actions/runs/52081714353) 已通过。正式模块名为 `littlewangzai-orz/moon-snapshot-audit`。注册表发布状态请用 `moon view littlewangzai-orz/moon-snapshot-audit@0.1.0` 查询。

## 作用域与调用方式回归验证

2026-12-27 在同一 Linux native 环境完成。基线为 [4d51a56](https://github.com/littlewangzai-orz/moon-snapshot-audit/commit/4d51a56435451d5f308bfc54d4330a4ee1efe221)。下文首次验收的 16 项测试和历史记录保留供对照。

- 将更新后的测试文件放回基线，原有 16 项通过，新增 8 项均失败。修复后 24 项全部通过。范围包括循环初值、迭代源、`nobreak` 分支、列表推导式、全限定调用、正反管道和目录结尾路径。例子中的 `for t in { t.snapshot(...); [1] }` 在计算待迭代的数组时仍使用外层测试参数，直到进入循环体才绑定新的 `t`。
- 在 14 个独立临时模块中分别运行原始用例和 13 种写法。每组共用路径时，预检都报告 SA001，更新通过 2/2，普通复跑通过 1/2。仅将第二个测试改用独立文件后，每组预检都返回 0，更新与复跑均通过 2/2。脚本校验审计结果、位置和拆分后的实际输出。共享情况下的执行结果为本次观察，后续 MoonBit 版本可能改变这一行为。
- [官方样本脚本](../scripts/official_samples.py) 从 core、moon、moonbit-docs、moonlex、moonyacc、parser 和 regexp.mbt 选取 10 个文件。逐个校验文件摘要后，核对 15 处调用的路径和坐标。原样为零冲突，临时修改文件名及目录后准确检出两组冲突，恢复后 JSON 与原样逐字节一致。本次用固定版本的本地副本执行，未运行第三方代码。
- 另对本机 SDK 的 core 执行只读扫描，1,726 份源码中检出 3 个目标，无共享或解析错误。跨 8 个仓库抽取的 36 份文件中，33 份可解析，另有两份官方错误示例和一份旧版 `derive` 语法产生 6 条解析诊断，正确返回 2。这批样本只作兼容性观察，不计为全部通过。与前述固定用例有重叠。

## 从源码仓库复跑

```bash
export PATH="$HOME/.moon/bin:$PATH"
moon version --all
moon update
./scripts/demo.sh
./scripts/verify.sh
cli="$PWD/_build/native/debug/build/cmd/audit/audit.exe"
python3 scripts/core_sample.py "$cli"
python3 scripts/official_samples.py "$cli"
python3 scripts/upstream.py "$cli" --variants
```

```text
moon 0.1.20261218 (6ec65ea 2026-12-18) ~/.moon/bin/moon
moonc v1.0.0-rc3+59b6157b9 (2026-12-22) ~/.moon/bin/moonc
moonrun 0.1.20261218 (6ec65ea 2026-12-18) ~/.moon/bin/moonrun
```

可选离线模式使用 `python3 scripts/official_samples.py "$cli" --source-dir <源码根目录>`。根目录下按仓库名和原始路径放置文件，版本和 SHA-256 见脚本的 `REVS`、`SAMPLES`。

## 首次验收的功能和证据

表中源文件及脚本路径相对仓库根目录，`$cli` 用上面的赋值。每项都对实际值作断言。

| 申报内容 | 代码和复现方式 | 本地结果 |
| --- | --- | --- |
| AST 预检，纯内存库与分组 API | `audit.mbt`、`scope.mbt`、`group.mbt`、`model.mbt`，`moon info --target native`，`moon run examples/consumer` | 公开接口仅暴露数据和 `audit`、`group`、`Report::exit_code` 等方法。示例先得 0，再以两条记录分组得 1，两个所有者。 |
| 原创跨文件冲突和修正 | `fixtures/*.mbt.txt`，`./scripts/demo.sh`，`scripts/e2e.py` 的 `demo` | red、blue 各在 3:3，共用 `__snapshot__/palette.txt`，一条 SA001、退出 1。仅 blue 改名或把它移到其他目录均为两个目标、退出 0。 |
| 同名、匿名、重复调用、三方和相同内容 | `audit_wbtest.mbt`，`moon test --target native` | 同一测试的两次调用保留两处，零冲突。三个独立测试即使同名同内容也只生成一个共享组，所有者按来源和声明起点区分。 |
| 注释、字符串、其他接收者与遮蔽 | `scope.mbt`，`audit_wbtest.mbt` 的 scope、guard、regex、pattern 用例 | 作用域内确定的重绑定被排除。保守情形给 SA002，成功模式之外的 else 仍能识别真正的测试参数。 |
| 跨行、中文、转义与 CRLF | `literal.mbt`、`audit_wbtest.mbt`，`moon test` | 实测中文及 emoji 前缀后为第 2 行第 17 列。Unicode 定长、花括号、旧代理对写法及旧八进制、十六进制按解码值归并。非法转义使整份文件退出归属判定。 |
| 动态名与路径边界 | `audit.mbt`、`group.mbt`，`moon test` | 变量、拼接、插值和简写得到四条 SA002。八种不支持的路径各得 SA003。提示不参与共享判定，未访问目标路径。 |
| 错误优先级与只读性 | `cmd/audit/scan.mbt`，`python3 scripts/e2e.py "$cli"` | 损坏文件加两份冲突文件同时保留 SA004 和 SA001，退出 2。无效 UTF-8、参数错误、链接及目录边界已覆盖。逐次比对临时树，另比对实际工作树的文件字节、修改时间、模式和链接。工作树比较排除 Git 元数据、构建目录和安装的依赖。 |
| 文本、帮助、清单与 JSON | `cmd/audit/main.mbt`，同一端到端命令 | 验证退出码 0、1、2，空输入提示、所有位置和建议。构建目录、快照目录、FIFO 和链接循环无误扫。扫描工具自身的 9 份源码得 0 个目标、0 条诊断。 |
| 固定种子独立参照 | `python3 scripts/reference.py "$cli"` | 种子 2839，128 项中 29 项无共享、99 项合计 174 个共享组。先按生成计划构造目录、测试序号和目标的预期映射，再渲染源码。比较目标、所有者、全部位置、诊断和退出码。重排文件创建顺序后再跑，JSON 逐字节相同。 |
| 构建与接口 | `scripts/verify.sh` 中 `moon fmt --check`、`moon check --target native --deny-warn`、`moon build --target native`、`moon test --target native`、`moon info --target native` | 本地通过，16 项 MoonBit 测试全部通过。已核读 `pkg.generated.mbti`，公开类型不暴露解析器内部数据。 |

## 干净副本与打包复验

**本地通过。** 在临时 HOME 里用 `scripts/install-linux.sh` 重新下载并校验 SDK 与 core，运行 `moon update`。从本地 Git 仓库执行 `git clone --no-hardlinks`，确认起初不存在 `_build` 与 `.mooncakes`。从副本运行 README 的演示、构建、帮助、清单、空输入 JSON、临时个人目录安装、CI 命令、消费示例、整套验证和两个隔离实验。演示与 README 输出用 `diff -u` 对比一致，最后 `git diff --exit-code` 通过且 `git status --porcelain` 为空。

- `moon package --list` 检查成功，生成 `_build/publish/local-moon-snapshot-audit-0.1.0.zip`。这是首版的本地包名。发布准备阶段已补全仓库链接并迁移至正式模块名。
- `python3 scripts/package_check.py` 检查 ZIP 内的 19 个文件，逐项对比允许列表与实际字节。仅含许可和归属、README、三份文档、库与测试、CLI 和必要接口及清单。构建目录、依赖、临时输入、脚本、账户文件和外部样本均不在包内。
- 上述脚本把 ZIP 解压到独立临时工作区，另建消费模块，通过 `moon work init library app` 导入解压的库。实测输出 `0 -> 1: lib/__snapshot__/log.txt (2 owners)`。这一步验证本地源码包，Mooncakes 发布后的远端拉取仍待本人授权。
- `.github/workflows/ci.yml` 固定 SDK 构建和归档 SHA-256，只读检出，在 Linux 运行核心验收，不上传、不发布。远端运行记录见本文开头。

## 两个隔离实验

**真实项目对照通过。** 人工核对 [diff_html_test.mbt 第 340 行](https://github.com/moonbitlang/core/blob/ac6556a86464df0a802ca46a04ceec747106f36d/diff/diff_html_test.mbt#L340) 和 [diff_word_test.mbt 第 244 行](https://github.com/moonbitlang/core/blob/ac6556a86464df0a802ca46a04ceec747106f36d/diff/diff_word_test.mbt#L244)。`scripts/core_sample.py` 校验这两份数据的 SHA-256，放入同一临时目录，仅改后者调用行，保留第 222 行注释。不运行或打包下载源码。

| 状态 | 目标 | 结果 |
| --- | --- | --- |
| 原版 | `real_world.html` 和 `word_diff.html` | 两个目标、零冲突、退出 0 |
| 后者改为 `real_world.html` | 一个共享目标 | 一条 SA001，调用为 340:3 与 244:3，声明为 161:1 与 221:1，退出 1 |
| 恢复 | 原来的两个目标 | 退出 0，JSON 与原版逐字节相同 |

**上游行为实验完成。** `scripts/upstream.py` 每次创建新模块 `local/snapshot-probe`，只导入 `moonbitlang/core/test`，仅在该模块更新快照。每轮先审计，后执行 `moon test --target native --update`，再原样执行 `moon test --target native`。

| 状态 | 审计 | 更新测试 | 普通复跑 |
| --- | --- | --- | --- |
| 共享 | 1，SA001 | 0，通过 2/2，`palette.txt` 为 `ocean\n` | 2，通过 1/2，red 在 `a_test.mbt:3:3` 失败，期望 ocean，实际 apple |
| 临时改名 | 0，无冲突 | 0，通过 2/2，分别保存 `apple\n` 与 `ocean\n` | 0，通过 2/2 |

上表中的 moon 测试进程退出 2 与本工具的退出码含义不同。这次写入顺序只反映本机观察。CI 不要求上游缺陷持续存在，外部样本与更新实验均分开运行。

## 复核与交付边界

本地时间线可用 `git log --reverse --format='%h %aI %s'` 复查。首次立项提交 `bb4592b`，行为契约、库测试、独立参照在产品实现提交 `b2e3920` 之前。独立复核定位了带守卫的分支、短路表达式、正则别名、带括号接收者、UTF-16 代理对、默认长度优先排序及文件名字节碰撞等反例，已缩小并添加回归。联测还纠正了可选名字被序列化为数组的问题。参见[调研记录](research.zh.md)和[立项说明](proposal.zh.md)。

**首次本地验收后的跟进事项**

1. [赛事官网](https://moonbitlang.github.io/Hackathon2026/)要求公开可追踪开发记录。[正式章程](https://bxup9uklfcb.feishu.cn/wiki/Dx4Bwd6D1i3GfHkajQCcF7SznEd)匿名访问跳转登录。请本人优先复核截止时间、项目资格、实质增量、公开记录和交件要求。本地工作已经发生，报名时如实列出，后续增量单列。
2. 已公开提交历史，更新了模块名、消费者导入路径和仓库地址。可运行 `bash scripts/publish.sh --check` 从当前 Git 提交的干净副本复核本地包。
3. 按官方通知提交申报、加入赛事群并用 GitHub ID 作昵称。领奖前如需登录 MoonBit365，使用报名账号并自行阅读协议。按通知分别完成报名和验收交件。
4. 模块维护者须在自己的终端完成 Mooncakes 登录。发布后从独立项目验证 `moon add littlewangzai-orz/moon-snapshot-audit@0.1.0` 和消费示例。

## 60 秒中文说明

两个测试各写了一份正确的输出，如果文件名和目录相同，更新时后写入的内容就可能替换前一个测试的参照。我们在隔离模块里看到，更新时两项都通过，原样再跑却有一项失败。这个工具在更新前读 MoonBit 语法树，找到测试参数对 snapshot 的直接调用，避免把注释或其他对象的同名方法算进去。它按源目录和解码后的文件名归并，所以异目录同名文件彼此独立，同一测试重复调用也能看到每个位置。对动态路径和不确定的遮蔽只给提示，无法判断分支实际执行情况或内容是否相同。AI 参与了资料核对、接口设计、实现、独立对照、调试和文档整理。参赛者可以用演示脚本核对结果，并需要自己理解技术选择、说明真实贡献和承担交付责任。
