# Comic List

从 `cdn.xn--49sp21ev1t.com` 的漫画详情接口，按 id 顺序扫描并生成书单：

```
1 名字
2 名字
57209 大王饶命
...
```

一行一个：`id 名字`，按 id 升序。接口不存在（404）的 id 直接跳过。

## 文件

- `Book.txt` —— 生成的书单，由 GitHub Actions 定期自动更新
- `fetch_books.sh` —— 扫描脚本（`curl --parallel` + `jq`）

## 本地运行

```bash
# 全量：从 id=1 扫到尾，覆盖 Book.txt
./fetch_books.sh

# 增量：从 Book.txt 最后一条之后接着扫，追加并去重
APPEND=1 ./fetch_books.sh

# 试跑：只扫到 60000
MAX_ID=60000 ./fetch_books.sh

# 自定义起点 / 输出 / 并发
START=30000 OUT=my.txt PM=800 ./fetch_books.sh
```

| 变量 | 默认 | 说明 |
| --- | --- | --- |
| `BASE` | `http://cdn.xn--49sp21ev1t.com/app/api/v2/detail` | 接口前缀 |
| `START` | 全量 `1`，增量 `最后一条-50` | 起始 id |
| `MAX_ID` | `0`（不限） | 最大 id |
| `OUT` | `Book.txt` | 输出文件 |
| `APPEND` | `0` | `1` = 增量追加，自动去重 |
| `BATCH` | `4000` | 每批 id 数 |
| `PM` | `1000` | 并发连接数（800~1200 较快） |
| `MISS_LIMIT` | `1000` | 连续多少个 404 视为到达末尾 |
| `TIMEOUT` | `30` | 单次请求超时秒数 |

依赖：`curl`（8.0+，需要 `--parallel-immediate`）、`jq`。不需要 Python。

## 自动更新

`.github/workflows/update-book.yml` 每 6 小时跑一次：

1. `APPEND=1 ./fetch_books.sh` 从书单最后一条往前 50 个的位置开始续扫；
2. 只把新增的 id 追加进 `Book.txt`，按 id 排序去重；
3. 只有文件真的变了才提交并推送。

也可以在仓库的 **Actions → update-book → Run workflow** 手动触发。
