**源头中转 [yeclaw.cc](https://www.yeclaw.cc/?aff=NQ7VQ4Q8)**

# 部署、验收和回退

适用于官方 Sub2API v0.2.34 及从 v0.2.30、v0.2.32 或 v0.2.33 升级到该版本的站点。请先按 [README](README.md) 选择全新安装或跨版本升级，在独立源码上完成构建。下面以 Linux、Docker Compose v2、原版 `docker-compose.yml`、应用服务 `sub2api`、数据库服务 `postgres` 为例。不同服务名、外置数据库、多个 Compose 文件或非默认项目名，应沿用自己的启动参数和备份流程。不要把生产数据放进源码或增量包目录。

## 1. 上线前

**组合限制**　缓存计费与一键副站在 5 个文件上存在冲突，涉及用量汇总、趋势、API 密钥缓存和分组管理。请勿将这两个包直接叠加，三包组合也未通过验收。两个已验证的组合均从官方 v0.2.34 干净 Git 分支开始，分别为「兑换码 + 缓存计费」和「兑换码 + 一键副站」。

本版使用官方 309 条迁移和一条缓存迁移。v0.2.31 起上游新增 `253_group_image_price_8k.sql`。应用按完整文件名分别识别它与 `253_cache_billing_cap.sql`。两个文件的名称、换行和校验和都需保留。预检接受旧版库中尚未应用的 8K 迁移，若已登记，则同时检查摘要与 `groups.image_price_8k` 列。v0.2.33 新增官方 `254_allow_8k_image_usage.sql`，允许 8K 图片并保留视频豁免。

v0.2.34 通过 `255_recreate_ops_alert_silences.sql` 补齐告警静默表和查找索引。首次启动前检查允许该迁移尚未登记。已登记时，预检会核对摘要、前置迁移、表结构和索引。正式启动后检查四条记录、用量表约束、8K 价格和缓存阈值。

1. 先核对运行版本和实际分支。以 [README.md](README.md) 的步骤在隔离的源码副本构建。不要用干净官方镜像覆盖已有定制系统。自定义分支需在自己的源码上移植、构建和验证。
2. 选择独立测试库先验证。复用原站所有配置和持久卷，不替换 `.env`、管理员、密钥、支付、渠道或路由设置。不要重建数据库、Redis 或数据卷。
3. 确认应用数据库用户拥有更新表结构的权限。首次新程序启动时由原版迁移器自动执行 `253_cache_billing_cap.sql`。**不要提前手工执行该迁移**。它会给 `groups` 增加 `cache_billing_cap`，给 `usage_logs` 增加 `cache_billing_cap`、`cache_billing_shift`、`cache_billing_costs`。旧记录保持原计量。PostgreSQL 修改表结构需要短时表锁，繁忙站点应在低峰期操作。
4. 若同一数据库已有另一套缓存功能，先人工检查。同名字段、未识别的迁移和不一致的校验和都应停下来排查。不要强行删除迁移记录。

以下操作在同一终端执行。将 `KIT` 和 `cd` 改为本人实际目录。首次使用前请确认 `docker compose ... ps` 显示的就是正在使用的服务。示例使用 `--wait`、`--wait-timeout` 及 `--pull never`，旧版 Compose 需先确认支持。

```sh
KIT=/opt/packages/sub2api-cache-billing-v0.2.34
cd /opt/sub2api/deploy
base_compose() { docker compose -f docker-compose.yml "$@"; }
cache_compose() { docker compose -f docker-compose.yml -f "$KIT/compose.cache.yaml" "$@"; }
base_compose ps
docker image inspect --format '{{.Id}}' yeclaw-cache:0.2.34-r1
base_compose exec -T postgres sh -ec 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < "$KIT/preflight.sql"
```

新装应显示 `READY`，已安装同一迁移应显示 `INSTALLED`。如果出现错误，先停止。脚本只核对迁移记录和相关字段类型及非空属性，不读取客户账单。外置 PostgreSQL 用平时的连接方式运行 `psql -X -v ON_ERROR_STOP=1 -f "$KIT/preflight.sql"`，使用与应用相同的库和搜索路径。

## 2. 保护原服务

下面命令会保存现有运行镜像的精确标签和 PostgreSQL 自定义格式备份。备份可能含敏感数据，仅在本站保管。建议另存到可靠的备份介质，并在隔离库试恢复。使用大库快照或现有备份系统的站点可按自己的流程完成。

```sh
BACKUP="$PWD/.backups/cache-$(date -u +%Y%m%dT%H%M%SZ)"
(
  set -eu
  umask 077
  mkdir -p "$PWD/.backups"
  mkdir "$BACKUP"
  cid=$(base_compose ps -q sub2api)
  test -n "$cid"
  old_id=$(docker inspect --format '{{.Image}}' "$cid")
  old_tag="sub2api-previous:$(basename "$BACKUP")"
  docker image tag "$old_id" "$old_tag"
  printf '%s\n' "$old_tag" > "$BACKUP/previous-image.txt"
  printf '%s\n' "$old_id" > "$BACKUP/previous-id.txt"
  base_compose exec -T postgres sh -ec 'exec pg_dump -Fc -U "$POSTGRES_USER" -d "$POSTGRES_DB"' > "$BACKUP/db.dump"
  test -s "$BACKUP/db.dump"
  base_compose exec -T postgres pg_restore --list < "$BACKUP/db.dump" > "$BACKUP/contents.txt"
  test -s "$BACKUP/contents.txt"
  echo "Backup OK  $BACKUP"
)
```

**只在出现 `Backup OK` 并确认备份可用后继续。** 记录 `BACKUP` 的绝对路径。换终端后需要重新设置变量和函数。不要使用会随拉取变化的 `latest` 标签作为回退依据。

## 3. 切换应用

单实例 Compose 重建时会短暂停服。若要求持续在线，请使用站点已有的蓝绿发布或负载均衡流程。先部署同配置的候选实例，避免复用正在监听的端口或重复执行计划任务。待数据库迁移、健康探针和测试分组验收通过后切换流量，排空旧实例的流式连接。所有处理请求的节点统一版本后再给正式分组开启阈值，避免混用两套计费逻辑。

以下命令用于**允许短时重建的单实例**。覆盖文件只指定本地镜像和拉取策略。保留原有端口、配置、网络、环境变量和卷。

```sh
export SUB2_CACHE_IMAGE=yeclaw-cache:0.2.34-r1
cache_compose config --quiet &&
cache_compose up -d --no-deps --no-build --pull never --wait --wait-timeout 180 sub2api
cache_compose ps sub2api
cache_compose exec -T sub2api wget -q -O - http://localhost:8080/health
base_compose exec -T postgres sh -ec 'exec psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' < "$KIT/preflight.sql"
```

任一步失败都应停止启用并核查日志，必要时按第 5 节回退。核对正在运行的镜像 ID 与构建镜像相同，健康接口正常且数据库检查显示 `INSTALLED`。端口自定义时按实际容器端口验证。上述 `--wait` 只负责等待，失败不会自动切回。

确认成功后，在站点正式部署配置中固定新镜像和拉取策略，或长期将 `compose.cache.yaml` 作为最后一个覆盖文件使用。不要只靠当前终端环境变量。后续仅用原 Compose 文件执行更新可能切回官方镜像。升级到其他版本前先在独立分支移植并测试增量。

## 4. 验收和启用

- 使用测试分组先验证关闭状态。新装默认值为 0。已有分组保留原有设置，升级时请勿批量重置。确认后台分组可读写，登录、原路由和已有业务正常。
- 在独立测试分组配置 95%，用有同意授权的测试账号发起普通请求和流式请求。核对同一请求的响应、用户记录、API Key 用量、管理员结算栏以及实际扣费。测试时避免拿重发的另一笔请求作同笔实测对照。
- 管理员检查实测不超过 95% 时读缓存数量不变。严格超过时，计费读取应在向下取整的 94% 和 96% 允许量之间，且不大于实测。普通输入增加量等于缓存读取减少量，写入和输出保持原值。计费单价、倍率、订阅和免费 Fast 仍遵循原业务规则。
- 验证 WebSocket 时用新连接连续测试多轮。切换分组阈值后给已有连接排空或重连。查看异步日志落账后再对照用户记录。
- 正式启用前公布各分组结算规则。若日志出现 `cache_cap_price_unavailable`、`customer_price_unavailable`、`customer_usage_write_failed` 或持续的扣费异常，立即暂停启用并定位原因。

## 5. 三种回退

**仅停用计费调整**。在后台关闭相应分组开关或设为 0。保留当前程序读取历史结算记录的能力。已经完成的扣费不随阈值变化重新计算。

**回退运行版本**。先停用已开启的分组并排空正在进行的请求。若新服务起不来，可直接用已保存的旧镜像恢复服务。以下命令沿用第 2 节的 `BACKUP` 目录。

```sh
(
  set -eu
  export SUB2_CACHE_IMAGE="$(cat "$BACKUP/previous-image.txt")"
  test -n "$SUB2_CACHE_IMAGE"
  test "$(docker image inspect --format '{{.Id}}' "$SUB2_CACHE_IMAGE")" = "$(cat "$BACKUP/previous-id.txt")"
  cache_compose up -d --no-deps --no-build --pull never --wait --wait-timeout 180 sub2api
  cache_compose exec -T sub2api wget -q -O - http://localhost:8080/health
)
```

回退后同步恢复长期使用的部署配置和镜像标签。新字段及迁移记录可以保留。旧程序不会解释新增结算快照，历史用量可能重新显示原始拆分。请保留对账所需的快照和备份。不要直接恢复上线前数据库覆盖上线后新增的合法交易。

**回退源码**。在构建机执行下列命令，参数是原源码目录。它不会切换容器或执行 SQL。

```sh
python3 "$KIT/install.py" rollback --source "$SRC"
```

若安装意外中断，先确认没有其他安装进程，检查同级 `.<源码目录名>.cache-billing.lock` 内的 PID。仅在确认锁已失效后手工移走该锁，再使用 `rollback`。如果目标文件已被人工修改，请保留现场，结合备份逐项合并。
