# Архитектура NexRoute 0.9.3 🏗️

## Принцип

NexRoute не заменяет сетевой движок zapret. Проект создаёт контролируемый Windows distribution поверх immutable Flowseal `1.10.3`, добавляя service isolation, diagnostics, native desktop tools, transactional updates и verifiable release evidence.

```text
Immutable Flowseal 1.10.3 archive
        │
        ├── winws + WinDivert + payloads
        ├── 22 upstream strategy launchers
        ├── lists / utils / service.bat
        └── committed SHA-256 + required paths
                       │
                       ▼
              Build-Release / Build-Package
        ├── validates upstream identity
        ├── applies 24 tracked patch targets
        ├── copies NexRoute overlay/runtime
        ├── compiles 4 native Windows tools
        ├── generates icon and shortcut
        ├── verifies package behavior
        └── creates ZIP + SHA-256
                       │
                       ▼
                 Release workflow
        ├── online and offline rebuild gates
        ├── signed validation JSON/Markdown
        ├── 4-subject artifact attestation
        ├── verification before publication
        └── stable GitHub Release
```

Flowseal 1.10.3 содержит 22 upstream-стратегии, включая `general (ALT13).bat`. Для 21 специализированного профиля NexRoute источник истины — `overlay/.service/strategy-manifest.json` (schema v1, strategy set 0.7.0). Генератор `nexroute-strategy-refresh.ps1` не хранит больше каталог внутри PowerShell; старые значения и BAT-байты подтверждаются golden tests. Patch report по-прежнему содержит 24 target-а: 22 стратегии, `service.bat` и `utils/test zapret.ps1`.

## Strategy Manifest

Источник: `overlay/.service/strategy-manifest.json`. Схема не допускает неизвестные поля, произвольные команды и опасные пути. Валидатор `nexroute-strategy-manifest.ps1` нормализует параметры перед передачей в прежний генератор BAT.

Во время сборки manifest проверяется до изменения файлов. Сгенерированные результаты связаны SHA-256 в `.service/strategy-refresh-report.json` и `.service/patch-report.json`; финальная проверка пакета повторно вычисляет manifest digest и per-profile hashes. Release validation публикует те же provenance данные.

В runtime приложение читает только установленные локальные JSON/BAT-файлы: Strategy Builder показывает read-only projection, preview и worker selection используют те же ID и имена файлов. Сеть не используется для загрузки произвольных стратегий. Подробнее: [STRATEGY_MANIFEST.md](STRATEGY_MANIFEST.md).

## Безопасность runtime 0.7.3

Общий модуль `nexroute-runtime-safety.ps1` и entrypoint `nexroute-runtime-action.ps1` ограничивают системные изменения принадлежащими установке службами и процессами. Общая блокировка worker host и updater предотвращает перекрытие операций. Подробности: [RUNTIME_SAFETY_073.md](RUNTIME_SAFETY_073.md).

## Service Matrix worker runtime 0.7.2

Отдельные winws-workers управляются локальным process supervisor. Владение PID проверяется по времени старта и исполняемому файлу; лишний supervisor не стартует благодаря installation-scoped mutex. Failover происходит per-service с cooldown, затем делает запись состояния. Общие host/IP scopes выводятся как предупреждения с partial-coverage marker. Нативный диагностический ZIP не содержит PID и списков. См. [WORKER_RUNTIME_072.md](WORKER_RUNTIME_072.md).

## Strategy Lab и диагностика 0.7.1

Для рейтинга учитываются HTTP/HTTPS-результаты. DNS/TLS/ICMP/HLS/DPI наблюдения не меняют score. Certificate validation работает через стандартный .NET TLS trust path. Новый модуль nexroute-diagnostics-071.ps1 экспортирует только allowlisted статусы и findings; внутренний schema 3 сохранён, экспорт имеет отдельный schema 4. Подробный контракт — [STRATEGY_LAB_DIAGNOSTICS.md](STRATEGY_LAB_DIAGNOSTICS.md).

## Control layer

| Компонент | Ответственность |
|---|---|
| `overlay/.service/nexroute-console.ps1` | classic numeric Control Node (0.2.2-style) и feature routing |
| `overlay/.service/nexroute-services.ps1` | Service Matrix controller и runtime generation |
| `overlay/.service/next/nexroute-runtime-extensions.ps1` | deterministic loading order новых runtime modules |
| `overlay/.service/next/nexroute-workers.ps1` | worker lifecycle и persisted state |
| `overlay/.service/next/nexroute-worker-plans.ps1` | service/address-family plans и scope validation |
| `overlay/.service/nexroute-worker-host.ps1` | packaged worker entrypoint |
| `overlay/.service/next/nexroute-strategy-lab-v2.ps1` | базовые measurements/media probes |
| `overlay/.service/next/nexroute-strategy-lab-classic.ps1` | интерфейс и расширенный probe orchestration Strategy Lab 0.6.5 |
| `overlay/.service/next/nexroute-update-transaction.ps1` | detached update transaction и rollback |
| `overlay/.service/next/nexroute-attestation-v2.ps1` | four-subject release verification и receipt install |

## Per-service runtime

Service Matrix создаёт отдельный worker plan для каждого enabled service assignment.

Worker identity включает:

- service ID;
- strategy ID;
- address family;
- PID file;
- log file;
- hostlist/IPSet paths;
- TCP/UDP capture scope;
- persisted health/failover state.

Supervisor отклоняет duplicate capture scopes до запуска. Stop/failover одного worker не завершает unrelated processes.

```text
Service Matrix state
        │
        ▼
Worker plan catalog
        │
        ├── youtube / ipv4 / strategy A / PID + log
        ├── youtube / ipv6 / strategy A / PID + log
        ├── discord / dual-stack / strategy B / PID + log
        └── telegram / ipv4 / strategy C / PID + log
```

## Deterministic failover

Health state использует:

- consecutive-failure threshold;
- recovery threshold;
- cooldown;
- maximum switch count;
- persisted history;
- synthetic healthy/degraded/failed probes.

Failover заменяет только failed service worker. Healthy PIDs сохраняются.

## Address-family contract

IPv6 support не ограничивается CIDR parsing.

Runtime содержит:

- IPv4/IPv6 classification;
- A/AAAA family filtering;
- family-selected TCP и HTTP probes;
- IPv4-only, IPv6-only и dual-stack plans;
- non-overlapping scopes;
- explicit unsupported limitation при отсутствии upstream capability.

Live ISP behavior остаётся вне synthetic CI proof.

## Strategy Lab measurement layer

Strategy Lab сохраняет schema-versioned history в:

```text
.service/history/strategy-lab/
```

Measurement contract:

- download: streamed multi-megabyte payload, bytes, elapsed time и Mbps;
- YouTube: HLS master manifest, variant playlist и media segment;
- realtime: TCP/TLS reachability отдельно от UDP readiness;
- scoring: availability, throughput, latency, jitter, loss и explicit readiness fields.

Native Dashboard читает те же history documents, что и terminal UI.

## DNS и network profiles

DoT использует pinned local resolver с checksum, loopback lifecycle, direct/system probes и DNS snapshot rollback.

DoH использует Windows platform capability только при наличии required cmdlet; live routing не объявляется без adapter-level evidence.

Network profile identity основана на interface GUID и category/media properties. Startup reconciliation восстанавливает состояние после restart.

## Native desktop layer

Системный .NET Framework compiler создаёт:

```text
NexRoute.Tray.exe
NexRoute.Notifier.exe
NexRoute.Dashboard.exe
NexRoute.Validation.exe
```

### Tray

- single-instance mutex;
- NotifyIcon menu;
- service actions;
- startup task management;
- Dashboard/Viewer launch;
- recovery paths.

### Notification broker

```text
ToastGeneric + ToastNotifier.Setting
        ↓ failure/disabled
NexRoute.Notifier native balloon
        ↓ unavailable
legacy PowerShell / console
```

Atomic history хранит channel, attempts и errors.

### Dashboard

- Strategy Lab data store;
- metric/strategy filters;
- interactive chart zoom/tooltips;
- light/dark/system themes;
- accent colors.

### Validation Viewer

- schema/product/version validation;
- unique check IDs;
- supported status validation;
- overall/check consistency;
- explicit limitations;
- local attestation receipt digest matching.

Builder компилирует repository C# sources напрямую. Build-time regex source rewrite запрещён acceptance test.

## Diagnostics and repair

Conflict diagnostics разделяет:

- evidence-backed findings;
- known product evidence;
- unknown products;
- absent/unproven conditions.

Repair transaction создаёт snapshot до изменений, выполняет apply, verification и rollback. Покрываются firewall, VPN metrics, WinDivert service, DNS, route/adapter и Defender exclusion cases.

## Strategy Builder

Builder использует typed definition для filters, ports, desync modes, repeats, fake payloads и list files.

Unsafe broad/unscoped/path-traversal/protocol-incompatible definitions отклоняются. Preview и launched worker получают один argv array; parser/serializer round-trip не должен менять command.

## Transactional updater

Updater flow:

```text
stable release metadata
        ↓
4 exact immutable assets
        ↓
checksum + 4 attestations
        ↓
signed JSON validation
        ↓
package structural verification
        ↓
backup + detached handoff
        ↓
stop / replace / start
        ↓
health policy
   ┌────┴────┐
 commit    rollback
```

Migration fixtures покрывают 0.4.1 и 0.5.0 -> 0.6.0.

## Release validation and trust

Workflow создаёт validation schema v1 с:

- environment/provenance;
- package/upstream/native identities;
- required automated checks;
- experimental/unsupported limitations;
- derived overall status.

ZIP, checksum, JSON и Markdown attested вместе. Portable verifier устанавливает report и digest-matched receipt атомарно.

## Source versus Release

### Git repository

- PowerShell/BAT/C# sources;
- JSON configuration;
- website;
- tests/workflows;
- documentation and licenses;
- no generated executable/archive artifacts.

### GitHub Release

- Flowseal runtime and strategies;
- generated icon/shortcut;
- four native executables;
- portable verifier and resolver;
- package provenance;
- ZIP + checksum;
- validation JSON + Markdown.

## Trust boundary

Automated gate proves source contracts, package identities, synthetic workers, updater rollback, native self-tests, online/offline rebuild and signed report consistency.

It does not prove ISP-specific bypass, visible interactive desktop behavior, physical adapters, live DoH routing or full live IPv6 bypass. Those remain explicit limitations.

Artifact attestation is not Windows Authenticode code signing.

## Upstream update process

Flowseal update requires a dedicated PR:

1. review release notes and source/asset changes;
2. verify exact archive and digest;
3. update manifest;
4. inspect all 24 patch targets;
5. rebuild online/offline;
6. run full behavioral and desktop gate;
7. validate Windows 10/11 live scenarios separately;
8. update changelog, release notes and limitations.

## Runtime Architecture 0.8.0

Supervisor делает сетевые пробы вне общего mutex и применяет переход под ним только при совпадении revision, PID и поколения. После трёх последовательных переключений worker переходит в failed; три успешных пробы сбрасывают счётчик. Ошибка регистрации запущенного процесса инициирует компенсирующую остановку.

## Quality & Observability 0.9.0

JSONL журнала, strategy-switches и мониторинга ограничиваются 4 MiB на файл (активный плюс три ротации); запись сериализуется установочным mutex, oversized record отклоняется. Самые старые ротации удаляются при записи; активный oversized legacy log переносит ограниченный хвост целых строк. История Lab ограничена 30 временными парами JSON/CSV и 64 MiB, кроме самой свежей пары. Сохраните нужные старые отчёты до обновления. Резервные копии, recovery и произвольные пользовательские имена не затрагиваются. Это локальная retention policy, не измерение реальной сетевой нагрузки.

Tray использует JSON-контракт `nexroute-runtime-action.ps1 -Action Status`: режим, состояние legacy, running/total/unhealthy workers и допустимые операции. Нативный Tray запрашивает его асинхронно с timeout; неизвестное или устаревшее состояние запрещает действие. Чужая legacy-служба не считается собственной; worker-only режим не имитирует legacy restart.

`scripts/Measure-Runtime090.ps1` reproduces three cold PowerShell launches and 300 fixture writes with/without an 8 KiB ×4 retention limit. Windows CI retains `runtime-benchmark.json` in the smoke artifact. This is a local synthetic baseline, not actual network load or recovery timing.


## 0.9.1 — Performance & Stability

Managed JSONL writers validate the common parent chain under the per-stream lock, validate every exact rotation leaf, and use .NET file operations. Path trust is never cached between writes. This is not a replacement for installation ACLs. The benchmark compares the exact 0.9.0 writer and the current writer on one host. The Dashboard and Tray compile the same RuntimeStatus.cs, query the installation-scoped status off the UI thread, and represent invalid/unknown status explicitly. Strategy Lab refuses unrecoverable worker setups and verifies the legacy service command/state before recommending results.

## 0.9.2 — DNS Recovery & Task Isolation

Консоль и монитор вызывают одну функцию `Set-NrDnsProvider`. Общий именованный mutex сериализует операции NexRoute на компьютере. Имя задачи DoT по-прежнему зависит от пути установки. Перед заменой проверяются единственное действие, путь, аргументы и рабочая папка. Планировщик получает новую команду после прямой и системной проверки. При ошибке каждый этап отката фиксирует отдельный результат. [Сценарии отказа и ручное восстановление](DNS_RECOVERY.md).

## 0.9.3 — Update Integrity & Recovery

Сборщик и установщик используют один файл `nexroute-package-inventory.ps1`. При установке загружается локальный код проверки. Сверка распакованного дерева выполняется после проверки аттестаций, до добавления отчётов и пользовательских данных. Сначала сохраняется снимок процессов и журнал `stopping`. Переход в `replacing` разрешает замену файлов. При следующем обращении установщик проверяет принадлежность, версии и хеши копии до восстановления.
