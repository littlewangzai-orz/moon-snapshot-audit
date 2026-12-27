# 调研与实现依据

检索日期为 2026-12-27（北京时间）。以下是当次检索记录，索引、排序和问题状态可能变化。

## 需求与上游边界

- [moon #2839](https://github.com/moonbitlang/moon/issues/2839) 于 2026-12-24 UTC 提出。查阅时仍开放。报告在 Linux arm64 的 native、JS、Wasm、Wasm GC 上观察到共用文件而写入不同内容时，更新全部通过，普通复跑失败一个。相同内容对照可通过。本项目的本机复现仅覆盖 x86-64 native，详见[验收记录](acceptance.zh.md)。
- [文件快照手册](https://docs.moonbitlang.com/en/stable/language/tests.html#snapshot-tests)展示测试参数与命名参数。[固定版 apply_snapshot](https://github.com/moonbitlang/moon/blob/8b0596dc673098e10c9abc0fa814c17e99479ffe/crates/moon/src/run/runtest/expect.rs#L761-L794) 逐条处理结果，解析源文件的规范路径，取其父目录，拼接 `__snapshot__` 和文件名，内容不同则写入。审计仅作相对路径的词法归并，既不读取目标也不判断内容。
- GitHub PR 检索 `repo:moonbitlang/moon is:pr snapshot`，按最近更新查看 30 项。核读了 [#2767](https://github.com/moonbitlang/moon/pull/2767) 的集成测试调整，以及已关闭的 [#2573](https://github.com/moonbitlang/moon/pull/2573) 和关联的 [core #4885](https://github.com/moonbitlang/core/pull/4885)。单个测试命中快照后如何继续执行，与多个测试是否共同引用一个目标是两个问题。即使更新行为日后改变，跨文件清单仍能用于评审。
- 参照 [parser](https://mooncakes.io/docs/moonbitlang/parser)、[syntax](https://mooncakes.io/docs/moonbitlang/parser/syntax)、[字符串语法](https://docs.moonbitlang.com/en/stable/language/fundamentals.html) 和 [native CLI 教程](https://docs.moonbitlang.com/en/stable/tutorial/cli-quickstart.html)。本机读取 `.mooncakes/moonbitlang/{parser,parser/syntax,lexer/basic}/pkg.generated.mbti` 及访问器实现，先在一次性模块用 14 行测试打印 AST，再写产品。`TopTest` 给出参数和声明起点，`DotApply` 给出接收者与调用起点，`Labelled` 区分命名参数，`Constant(String)` 保留反斜杠转义。位置由 `lnum` 与 `cnum - bol + 1` 得到。含中文和 emoji 的第二行 `  ignore("中🍀"); ctx.snapshot(` 中 `ctx` 起始列为 17。对应回归见 `audit_wbtest.mbt`。
- 核对 [SDK 下载页](https://www.moonbitlang.com/download)、[官方安装脚本](https://cli.moonbitlang.com/install/unix.sh) 及[打包排除规则](https://docs.moonbitlang.com/en/stable/toolchain/moon/module.html)。选择当时稳定渠道提供的 rc3 构建。固定版本 SDK 压缩包与官方同址 `.sha256` 的摘要一致，core 压缩包的同址校验文件请求返回 403，安装脚本中的 core 摘要取自本次固定版本 HTTPS 下载，用于重跑时检测内容漂移。
- 核对[赛事官网](https://moonbitlang.github.io/Hackathon2026/)十二月赛页面。流程为申报、资格审核、集中开发、验收。已有项目可申报，本期实质新增须有可追踪记录。公开页未给出具体截止日，也未明确禁止申报前开发。[飞书章程](https://bxup9uklfcb.feishu.cn/wiki/Dx4Bwd6D1i3GfHkajQCcF7SznEd)匿名访问跳转登录，未核实正文。报名时请本人核对最新要求。调研时仅有本地提交，后续已公开仓库和开发历史。

## 近似工具

执行 `moon search --help` 后实际检索，每个词使用默认上限 20。也对 [Mooncakes 模块索引](https://mooncakes.io/api/v0/modules) 当时的 4867 条记录，在名称、描述和关键词字段中作不区分大小写的子串匹配。两种查询的范围与排序不同。

| 查询词 | `moon search --json` 返回条数 | 模块索引子串匹配 |
| --- | ---: | ---: |
| `snapshot` | 20 | 41 |
| `snapshot-testing` | 20 | 1 |
| `snapshot audit` | 20 | 0 |
| `snapshotlint` | 14 | 0 |

GitHub 仓库搜索 `language:moonbit snapshot` 返回 19 项。`moonbit snapshot-testing`、`moonbit snapshot audit`、`moonbit snapshotlint` 初次请求受限，重试成功后各返回 0 项。检索限于公开可见元数据和本次阅读的项目，不能据此主张唯一性。

| 近似项目 | 与本项目的区别 |
| --- | --- |
| [illusory0x0/inspect 0.1.1](https://mooncakes.io/docs/illusory0x0/inspect) | 用元编程扩展运行测试时的期望值和源码更新。这里在运行前提取文件快照引用，不更新源码。 |
| [bobzhang/scrut 0.1.6](https://mooncakes.io/docs/bobzhang/scrut) | 执行 Markdown 或 Cram 中的命令并对比输出。这里读取 `.mbt` 的语法树，生成跨文件来源清单和 CI 诊断。 |

以上项目仅作功能对照。实现和红蓝样例独立编写。两个固定版 core 文件只在临时目录作为输入数据使用。
