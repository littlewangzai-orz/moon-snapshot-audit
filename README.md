# moon-snapshot-audit

在更新 MoonBit 文件快照前，找出可能互相覆盖的测试，并列出每一个调用点。

演示脚本随 [GitHub 源码仓库](https://github.com/littlewangzai-orz/moon-snapshot-audit) 提供。在已安装 MoonBit 的 Linux / WSL2 环境中，从仓库根目录运行。

```sh
./scripts/demo.sh
```

脚本把两份原创源码复制到临时目录，先要求预检**恰好返回 1**，再只把临时副本中 blue 使用的文件改成 `ocean.txt`。本机实际输出如下。

```text
Before
SA001  __snapshot__/palette.txt  Multiple tests share this target and may overwrite each other.
a_test.mbt:3:3  test "red" (declared at 1:1)
b_test.mbt:3:3  test "blue" (declared at 1:1)
  Give each test a distinct snapshot filename.
Files 2 | Targets 1 | Conflicts 1 | Hints 0 | Errors 0
exit 1
After renaming the temporary blue fixture
__snapshot__/ocean.txt
b_test.mbt:3:3  test "blue" (declared at 1:1)
__snapshot__/palette.txt
a_test.mbt:3:3  test "red" (declared at 1:1)
Files 2 | Targets 2 | Conflicts 0 | Hints 0 | Errors 0
exit 0
```

[moon #2839](https://github.com/moonbitlang/moon/issues/2839) 记录过更新全绿、随即复跑失败的现象。[上游路径逻辑](https://github.com/moonbitlang/moon/blob/8b0596dc673098e10c9abc0fa814c17e99479ffe/crates/moon/src/run/runtest/expect.rs#L761-L794)让同目录的两个测试可能写到同一个文件。即使输出相同，预检也会列出共享关系。这里只能确认静态引用，不能断言运行时一定覆盖或失败。

## 从源码安装和使用

支持 Linux / WSL2 native。在 x86-64 上实测。构建需 Bash、GCC 等原生编译工具和 MoonBit，验证脚本另用 Python 3.10+ 标准库。首次获取 SDK、注册表和依赖需要网络。可使用[官方工具链](https://www.moonbitlang.com/download)，也可在全新目录安装本项目实测版本。

```sh
# 仅在尚无合适 SDK 时执行。目标目录必须尚不存在。
bash scripts/install-linux.sh "$HOME/.moon-audit-sdk"
export PATH="$HOME/.moon-audit-sdk/bin:$PATH"
```

若已有默认安装，只需 `export PATH="$HOME/.moon/bin:$PATH"`。以下命令在工具仓库内运行。

```sh
moon update
moon build --target native
cli="$PWD/_build/native/debug/build/cmd/audit/audit.exe"
"$cli" --help
"$cli" --list .
"$cli" --json fixtures
# 可选，将可执行文件复制到个人目录
install -Dm755 "$cli" "$HOME/.local/bin/moon-snapshot-audit"
```

构建产物的 `.exe` 后缀来自 moon，在 Linux 上可直接执行。运行 `moon-snapshot-audit [--list] [--json] [目录或单个 .mbt 文件]`。省略路径时扫描当前目录。默认显示问题、建议和摘要，`--list` 额外列出每个可确定的目标与所有调用。`--json` 始终包含完整清单，和 `--list` 同用时也只输出一个 JSON 对象。扫描阶段不调用 moon、不执行输入项目、不访问推算出来的快照路径。

## 怎样确定归属

1. 递归读普通 UTF-8 `.mbt` 文件，包括普通源码、`_test.mbt` 和 `_wbtest.mbt`。跳过 `.git`、`.mooncakes`、`_build`、`target`、`node_modules`、`__snapshot__` 及符号链接。显式输入含链接、不可读或文件类型不支持时返回 2。目录是相对路径根，单文件以其父目录为根。支持可无损表示为 UTF-8 的路径，源路径不能含控制字符。假设扫描期间文件树稳定，检查文件类型和读取是分开的操作。
2. 用 [parser](https://mooncakes.io/docs/moonbitlang/parser) 的 `parse_string` 和 [IterVisitor](https://mooncakes.io/docs/moonbitlang/parser/syntax) 访问顶层 `test`。识别显式首个位置参数，例如 `(ctx : @test.Test)`、`(ctx : Test)` 或未写类型的 `(ctx)`。支持 `ctx.snapshot(filename="...")`、`@test.Test::snapshot(ctx, filename="...")`，以及用 `|>` 或 `<|` 传入测试参数的全限定调用。处理括号、类型约束、分行、匿名测试及嵌套条件。排除注释、普通字符串和无关接收者。循环和列表推导式按作用域分别检查迭代源、初值、循环体与结束分支。确定被局部变量遮蔽时忽略，无法消歧时提示。
3. 文件名先解码双引号字符串里的转义，例如 `a\u002eb` 与 `a.b` 相同。以 `/` 分段，保留大小写、空格、反斜杠和 Unicode 原貌。拒绝绝对路径、任意 `..` 段、C0/C1 控制字符及 DEL。合并内部重复分隔符，去掉内部或开头的 `.` 段。空路径、以 `/` 或 `/.` 结尾的目录路径报告 SA003，不参与文件分组。按 **源文件父目录 / __snapshot__ / 归一化文件名** 分组。例如 `lib/a.mbt` 中的 `./d//p` 指向 `lib/__snapshot__/d/p`，不会和 `other/a.mbt` 的同名文件合并。仅作词法处理，不检查目标是否存在、可写或实际指向同一 inode。
4. 测试身份由源文件和 AST 声明起点决定，附有属性时起点可能包含属性。一个测试重复使用目标仍保留每一处调用，两个以上不同测试共用才产生一条 SA001。位置从 1 开始，调用位置取整个调用表达式的起点，管道取整条管道表达式的起点。列数按 Unicode 码点计，不按字节、UTF-16 长度或显示宽度计。`  ignore("中🍀"); ctx.snapshot(` 中的 `ctx` 从第 17 列开始，CRLF 算一次换行。
5. 不做完整类型推断、导入别名解析、跨函数或运行时分支分析。未指定包名的 `Test::snapshot` 可能来自其他类型，不作匹配。通过别名、包装函数、链式返回值间接调用可能漏报。不同构建条件下互斥的测试仍可能同时列出。多行字符串语法、拼接、插值、变量和参数简写不推测结果。二进制文件、Markdown 内嵌测试不在范围内。解析器并非完整编译器，有语法报告的文件整体丢弃，其余文件继续分析。

## 诊断与 CI

| 编号 | 含义 | 处理方法 |
| --- | --- | --- |
| SA001 | 多个测试共用一个目标 | 每个测试使用独立文件名，或人工审查有意的共享 |
| SA002 | 动态名称、非单一字面量或接收者可能被遮蔽 | 检查变量作用域，尽可能用明确的字面量 |
| SA003 | 不支持的快照路径 | 使用非空相对文件名，避免以 `/` 或 `/.` 结尾 |
| SA004 | 读取或解析失败，分析不完整 | 核查所列源码、路径、权限与编码后复扫 |

退出码 **0** 表示完成且无共享，允许提示。**1** 表示有共享。**2** 表示参数错误或扫描不完整，优先级最高。合法扫描的 `--json` 在 0、1、2 下都输出可解析的报告，参数错误另看 `--help`。已安装命令并加入 PATH 后，在待查仓库的 CI 步骤里可运行以下脚本。

```sh
code=0
moon-snapshot-audit --json . > snapshot-report.json || code=$?
case "$code" in
  0) echo "Scan complete, review hints if present" ;;
  1) echo "Shared snapshot targets" >&2; exit 1 ;;
  2) echo "Incomplete scan or invalid arguments" >&2; exit 2 ;;
  *) echo "Unexpected scanner failure" >&2; exit "$code" ;;
esac
```

`schema_version` 为 1。`summary` 包含 `files`、`targets`、`conflicts`、`hints`、`errors`。`files` 计入已读入但解析失败的源码，读取失败只进诊断。`targets[].path` 对应 `owners[]` 中的 `file`、`name`（匿名为 `null`）、`declaration`、`calls[]`。`diagnostics[]` 给出编号、描述、建议和主位置，SA001 还带目标及全部所有者。不可确定的字段可省略。空目录有 `notice`。目标和来源按 UTF-16 码元字典序排列，位置按行、列排序，输出使用标准 JSON 序列化，无时间戳和机器根路径。

## 在 MoonBit 中调用

在另一个 MoonBit 项目的根目录，可先用以下命令核对注册表版本，再安装依赖。

```sh
moon view littlewangzai-orz/moon-snapshot-audit@0.1.0
moon add littlewangzai-orz/moon-snapshot-audit@0.1.0
```

模块名为 `littlewangzai-orz/moon-snapshot-audit`。消费包的 `moon.pkg` 添加 `import { "littlewangzai-orz/moon-snapshot-audit" @audit }`，在同一工作区可直接运行 `moon run examples/consumer`。

```moonbit
fn main {
  let text =
    #|test "one" (t : @test.Test) { t.snapshot(filename="log.txt") }
  let report = @audit.audit([{ path: "lib/check.mbt", text }])
  println(Json(report).stringify())
}
```

`audit` 接收内存源码，可传 `read_errors=` 提供相对路径。`group` 直接接收已解码的 `Array[Reference]`，按记录中不同的有效来源统计文件数。两者都返回 `Report`，不依赖磁盘或外部进程。见[公开接口](pkg.generated.mbti)和[可执行消费示例](https://github.com/littlewangzai-orz/moon-snapshot-audit/blob/main/examples/consumer/main.mbt)。独立消费模块的实际构建在 `scripts/package_check.py` 中。

## 验证与来源

```sh
./scripts/verify.sh
# 可选。前两项联网获取固定版本源码，只扫描临时副本，不执行下载的代码。
python3 scripts/core_sample.py "$cli"
python3 scripts/official_samples.py "$cli"
# 在自建临时模块中实际更新与复跑。省略 --variants 只运行原始案例。
python3 scripts/upstream.py "$cli" --variants
```

脚本、演示夹具和工作流随源码仓库提供，发布包仅含库、CLI、测试、公开文档与许可文件。`verify.sh` 检查格式、native 检查与构建、测试、接口、实际 CLI、固定种子独立参照、发布包文件和独立消费。[GitHub Actions](https://github.com/littlewangzai-orz/moon-snapshot-audit/actions/workflows/ci.yml) 以只读权限在 Linux 运行这些检查。

实测 `moon 0.1.20261218`、`moonc 1.0.0-rc3+59b6157b9`、同版 core。直接依赖 `moonbitlang/parser 0.4.11`、`moonbitlang/lexer 0.4.6`、`moonbitlang/x 0.5.10`，传递依赖 `moonbitlang/moon_config 0.4.7`、`moonbit-community/prettyprinter 0.4.12`。清单均声明 Apache-2.0，详见 [NOTICE](NOTICE)。本项目采用 [Apache-2.0](LICENSE)。

[申报说明](docs/proposal.zh.md) · [调研、测试语法与上游依据](docs/research.zh.md) · [验收与 60 秒说明](docs/acceptance.zh.md)
