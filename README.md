# Comic List

从漫画详情接口按 id 顺序扫描，生成书单 `Book.txt`：

```
1 名字
2 名字
57209 大王饶命
...
```

一行一条，格式 `id 名字`，按 id 升序；接口返回“漫画不存在”的 id 直接跳过。

## 文件

| 文件 | 说明 |
| --- | --- |
| `Book.txt` | 书单，GitHub Actions 定期自动更新 |
| `fetch_books.sh` | 扫描脚本（`curl --parallel` + `jq`，无 Python 依赖） |
| `push-to-github.sh` | 首次推送到 GitHub 的辅助脚本 |
| `.github/workflows/update-book.yml` | 每 6 小时增量更新并提交 |

## 本地运行

```bash
# 全量：从 id=1 扫到尾，覆盖 Book.txt
./fetch_books.sh

# 增量：从 Book.txt 最后一条往前 50 个开始续扫，追加并去重
APPEND=1 ./fetch_books.sh

# 试跑：只扫到 60000
MAX_ID=60000 ./fetch_books.sh
```

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `BASE` | `http://cdn.xn--49sp21ev1t.com/app/api/v2/detail` | 接口前缀 |
| `START` | 全量 `1`；增量 `最后一条 - 50` | 起始 id |
| `MAX_ID` | `0`（不限） | 最大 id |
| `OUT` | `Book.txt` | 输出文件 |
| `APPEND` | `0` | `1` = 增量追加，自动排序去重 |
| `BATCH` | `4000` | 每批 id 数 |
| `PM` | `1000` | 并发连接数（800~1200 较快） |
| `MISS_LIMIT` | `6000` | 连续多少个 404 视为到达末尾（数据中有 2000+ 的空洞，别设太小） |
| `TIMEOUT` | `30` | 单次请求超时秒数 |

依赖：`curl` 8.0+（需要 `--parallel-immediate`）、`jq`。

## 推到 GitHub

在能访问 github.com 的机器上，进入本目录：

```bash
GH_USER=你的用户名 ./push-to-github.sh
```

如果仓库还不存在，先去 <https://github.com/new> 建一个空仓库（名字 `comic-list`，
**不要**勾选 README / .gitignore / license），再跑一次脚本。

也可以用 token 免交互：

```bash
GH_TOKEN=ghp_xxx GH_USER=你的用户名 ./push-to-github.sh
```

## 在线访问（GitHub Pages）

每次书单更新后会自动部署到 `gh-pages` 分支，站点地址：

- 网页：<https://tytysky.github.io/comic-list/>
- 纯文本：<https://tytysky.github.io/comic-list/Book.txt>

```bash
curl -L https://tytysky.github.io/comic-list/Book.txt -o Book.txt
```

`github.io` 走的是 GitHub Pages 的 CDN，和 `raw.githubusercontent.com` 是两套链路，
后者在某些网络下会被重置。

> **首次需要手动开启一次**：仓库 **Settings → Pages → Build and deployment**
> → Source 选 **Deploy from a branch** → Branch 选 **gh-pages** / **/(root)** → Save。
> 开启后约 1 分钟站点生效，之后每次更新自动重新发布，不用再管。

## 自动更新怎么工作

`.github/workflows/update-book.yml`：

1. 每 6 小时（cron `17 */6 * * *`，UTC）触发；改脚本推送到 main 时也会跑一次，也可在 **Actions → update-book → Run workflow** 手动跑；
2. `APPEND=1 ./fetch_books.sh` 从现有书单最大 id 往前 50 个开始续扫，
   扫到连续 6000 个 404 或请求直接耗尽为止；
3. 新增条目合并进 `Book.txt`，按 id 排序去重；
4. 只有 `Book.txt` 真的变化时才 `git commit` + `git push`（用 `GITHUB_TOKEN`，`permissions: contents: write` 已声明）；
5. 无论书单是否变化，都会生成 `index.html` + `Book.txt` 并强制推送到 `gh-pages`，供 Pages 发布。

每次运行大约 1~3 分钟（取决于新漫画数量），GitHub Actions 免费额度足够。

## 备注

- 接口每个 id 约 1 秒延迟，主要瓶颈是**网络往返**而不是带宽。
- 脚本用 curl 的 `--parallel` 多路复用连接，进程只起一次，比 `xargs` 逐条起 curl 快一个数量级。
- 响应开启 gzip，单条从约 30KB 降到 2~3KB。
- 单批里请求失败的 id 会以小并发补抓两轮，补抓仍失败的不会写进结果（避免把“网络错误”当成“没有这本漫画”）。
