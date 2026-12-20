**源头中转 [yeclaw.cc](https://yeclaw.cc)**

# yeclaw 公开版验证

2026-12-20 · Sub2API v0.2.30 · v0.1.1

在隔离的官方源码副本、模拟请求和一次性 PostgreSQL 实例验证。所有测试数据均为合成数据。

| 验证项目 | 本次结果 |
| --- | --- |
| 安装与回退 | 对照 5,027 个文件，安装器与 Git 正向应用的输出一致。重复安装、重复回退、安装前和回退前存在手工修改的场景通过。回退后全部文件逐字节一致 |
| 计费与协议 | 4 个 Go 包各完成 3 轮定向测试，覆盖阈值、按请求采样、协议用量与结算、原始账本、重复处理及账单。普通响应和 SSE 帧与预期字节串比对，WebSocket 核对轮次隔离和同一请求采样复用 |
| 前端 | Vue 类型检查、5 个测试文件共 74 项测试、Vite 生产构建通过 |
| 数据库 | PostgreSQL 17.12 临时实例验证迁移、约束、历史记录、单笔与批量用量写入。迁移前后预检结果分别为 READY 和 INSTALLED |
| 利润 | 在 11 条合成账单中验证分组、时间边界、订阅与管理员排除、缺少对照和保留负差额。两组已知差额分别为 +1 和 -3 |
| 构建 | Go 1.27.5 交叉编译 Linux amd64 内嵌前端版本成功。未在生产站点切换，也没有运行实际 Docker 部署 |

## 已知限制

- 原始适配阶段扩大到服务、仓储、网关、管理、DTO、用量统计和迁移 7 个 Go 包的短测时，服务包中的 `TestOllamaProbeCallback_StaleLongDoesNotOverrideNewShort` 与 `TestCommandCodeGatewayPassesThroughCatalogProtocols` 出现失败。两项在未改动的官方版本上分别复现 20/20 和 17/20 次，在增量版上分别复现 20/20 和 15/20 次。未修改相应模块。其余 6 个包通过。不能视为全量测试全部通过。
- 运行环境为 Windows，未用实际客户环境、生产流量或外置 PostgreSQL 做压力测试。请在部署目标环境先演练。首次升级与高并发流式请求需自行观察表锁、连接排空和账单写入延迟。
- 其他版本、已有冲突的二开和自定义数据库均需单独移植。源码校验通过并不能代替实际站点验收。

## 可复测命令

在已安装增量的源码根目录执行。需要对应版本的 Go、Node.js、pnpm 和原项目依赖。前端应在构建后端前完成生产构建。

```sh
(
  cd frontend &&
  pnpm install --frozen-lockfile &&
  pnpm exec vitest run src/components/admin/usage/__tests__/CacheBillingDetails.spec.ts \
    src/components/admin/usage/__tests__/UsageTable.spec.ts \
    src/views/admin/__tests__/GroupsView.openaiForcedTier.spec.ts \
    src/views/user/__tests__/UsageView.spec.ts src/i18n/__tests__/localeKeyCompleteness.spec.ts &&
  pnpm run build
)
```

```sh
(
  cd backend &&
  go test -mod=readonly -tags unit -count=3 -timeout 8m \
    -run 'CacheBilling|CustomerUsage|GatewayKeyUsageUsesCustomerBilling|APIKeyAuthSnapshotGroupForceOpenAI|SessionIDArg|PrepareUsageLogInsert|ScanUsageLog|OpenAIRecordUsage|RecordUsage_OpenAI|TestAPIKeyAuthCache.*Fast|TestUsage.*Daily|TestUsage.*Billing' \
    ./internal/service ./internal/repository ./internal/handler ./internal/handler/dto &&
  CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -mod=readonly -buildvcs=false -trimpath -tags embed \
    -ldflags='-s -w -X main.Version=0.2.30-yeclaw-cache.2 -X main.BuildType=release' -o ./sub2api-cache-test ./cmd/server
)
```

数据库测试 `TestCacheBillingPostgres` 仅供一次性本地测试实例运行。构建标签为 `unit,cachebilling_pg`，测试角色为 `cache_fixture`，环境变量 `CACHE_CAP_LOCAL_PG_PORT` 指向隔离实例端口。测试不需要生产凭据。额外的内存数据库驱动和外部模拟请求工具未打入增量包。
