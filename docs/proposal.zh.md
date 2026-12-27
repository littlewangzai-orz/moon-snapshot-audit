# moon-snapshot-audit · 立项说明

2026-12-27，首次本地立项时的范围与进度。下方进度和计划以首个提交为准。**交付时更新**　库、CLI、独立对照与本地打包均已实现。当前结果见[验收表](acceptance.zh.md)。[源码及提交历史](https://github.com/littlewangzai-orz/moon-snapshot-audit)已公开。此文档是 AI 辅助整理的工程记录，正式参赛申报书须由参赛者本人另行撰写。

**问题与用户**　[moon #2839](https://github.com/moonbitlang/moon/issues/2839) 报告了更新快照后全绿、原样复跑却失败的现象。两个测试可能写入同一文件，后写的内容会影响前一个测试的对照基准。面向 MoonBit 库作者、测试维护者和代码评审者，提供独立、只读的预检。

**三个场景**

1. 开发者在批量更新前找出重名快照，为各测试分配独立文件。
2. 评审者跨文件查阅一个快照由哪些测试引用，定位复制测试时遗留的文件名。
3. CI 读取 JSON，分别处理共享风险、需人工判断的动态名和扫描失败。

**已完成**　建立独立本地模块和 README。在 WSL2 上用 parser 0.4.11 解析了含中文、跨行和转义的测试，核对了测试参数、方法调用、命名实参和坐标。字符串常量保留转义文本，需再解码。尚未发布或提交报名。

**实现计划**　先固定原创双文件样例与错误用例，再实现纯 MoonBit 库，从顶层测试参数的直接调用提取静态引用，按源目录和规范化文件名分组。以声明位置区分同名测试，列出所有调用点。再接入 Linux/WSL2 native CLI、文本、清单、JSON 与退出码。用独立生成用例、标准库临时副本和隔离的更新实验复核，配置只读 CI 并检查打包清单。工具不执行被扫测试、不改快照，不判断运行时输出是否相同。

**演示**　同目录的 red 和 blue 分别向 palette.txt 写入不同内容。预检应列出两份源码第 3 行，返回 1。临时改名为 ocean.txt 后再查，应为两个目标，返回 0。移到不同目录也可消除共享。

**依据与参赛边界**　[快照语法](https://docs.moonbitlang.com/en/stable/language/tests.html#snapshot-tests) · [上游路径逻辑](https://github.com/moonbitlang/moon/blob/8b0596dc673098e10c9abc0fa814c17e99479ffe/crates/moon/src/run/runtest/expect.rs#L761-L794) · [解析器](https://mooncakes.io/docs/moonbitlang/parser) · [语法树](https://mooncakes.io/docs/moonbitlang/parser/syntax) · [原生 CLI](https://docs.moonbitlang.com/en/stable/tutorial/cli-quickstart.html)。[赛事官网](https://moonbitlang.github.io/Hackathon2026/)要求公开仓库、可追踪提交与本期实质增量。报名和验收以最新通知为准。[正式章程](https://bxup9uklfcb.feishu.cn/wiki/Dx4Bwd6D1i3GfHkajQCcF7SznEd)匿名访问跳转登录，须本人复核。保留真实开发记录，不把申报前成果计作未来计划。

**申报简介**

moon-snapshot-audit 是面向 MoonBit 开发者的只读快照预检工具。它在更新前解析测试源码，按目录和文件名汇总快照归属，列出共用目标的测试及调用位置，提示潜在覆盖风险。工具提供可嵌入的库、命令行清单和 JSON 报告，方便代码评审与持续集成。动态路径单独提示，扫描不运行项目测试，也不修改源码或快照。
