# Changelog 📝

Все заметные изменения NexRoute документируются в этом файле. Версии используют Semantic Versioning.

## 0.9.3 — Update Integrity & Recovery (2026-12-13)

- Установщик сверяет имена, размеры и SHA-256 файлов пакета с ведомостью CycloneDX. Для новых версий проверки включаются по порогу версии.
- Журнал обновления и ручного отката создаётся до остановки процессов. Фазы остановки и копирования восстанавливаются по-разному.
- Повреждённая или чужая копия блокирует откат до остановки процессов. Установщик сохраняет снимки DNS и использует общую для сеансов Windows блокировку.
- В CI добавлен переход с опубликованной v0.9.1 на собранный ZIP, повторная установка, два вида отката и завершение дочернего процесса в середине копирования.

## 0.9.2 — DNS Recovery & Task Isolation (2026-12-13)

- NexRoute проверяет путь, команду, время запуска, PID и владельца UDP/53 на обоих loopback-адресах. Пути с пробелами передаются одинаково при ручном запуске и через планировщик.
- Задача DoT обновляется после двух проверок DNS. Задачи другой установки, неоднозначные и активные задачи не меняются.
- При сбое отдельно восстанавливаются прежняя команда автозапуска, резолвер и DNS адаптеров. Ошибка одного семейства не отменяет попыток вернуть остальные. Итог отражён в `transaction.json`.
- Монитор и консоль используют общую реализацию смены DNS. При неудачной проверке перехода с DoT выбранный провайдер не записывается в настройки.
- Flowseal 1.10.3, стратегии, пользовательские списки и лицензии не менялись.

## 0.9.1 — Performance & Stability (2026-12-07)

- Оптимизированы проверки пути и ротация JSONL с прежними лимитами и межпроцессной блокировкой.
- Сравнение точного writer 0.9.0 и нового writer на одном runner; измерение локального старта/остановки и перезапуска тестового worker после выхода процесса.
- Tray и Dashboard: общий асинхронный runtime status, явные foreign/unknown состояния, основные RU/EN элементы и пометка исторического результата.
- Strategy Lab: отказ при активных/непроверенных workers, проверка legacy состояния и блокировка рекомендаций при ошибке восстановления.
- Flowseal 1.10.3, профили и параметры сетевых стратегий не изменены.

## 0.9.0 — Quality & Observability (2026-12-06)

- Strategy Lab: пять раундов, фиксированные цели, проверка полного расписания HTTPS, интервалы Wilson и разброс latency; stale context не используется.
- Управляемая JSONL-история: активный файл и три ротации по 4 MiB; до 30 отчётов Lab с бюджетом 64 MiB (последний сохранён даже если больше бюджета).
- CycloneDX 1.5 file inventory внутри ZIP, контроль файлов после распаковки, регулярный npm audit; обновление Next.js 16.2.0 → 16.5.0 (исходный critical/high audit устранён).
- Website: строгий комплект release assets, явный fallback и обновление Pages после release workflow.

## 0.8.0 — Runtime Architecture (2026-12-06)

- Worker supervisor: максимум три последовательных failover, backoff, повтор неудачного старта, сброс после трёх успешных проверок.
- Сетевой probe вне общей блокировки; состояние перепроверяется по revision, поколению и PID.
- Компенсирующая остановка при ошибке регистрации процесса; повреждённое состояние не блокирует остановку исправных соседей.
- Проверка scoped filters и обнаруженных пересечений; установка tray и worker tasks проверяет точное действие.
- Strategy Lab: привязка рекомендаций к локальному контексту и сроку 24 часа.
- Регрессии runtime и синхронизированные метаданные; Flowseal 1.10.3 без изменений.

## 0.7.4 — Critical Safety Hotfix (2026-12-06)

- Обязательная аттестация четырёх assets, связь validation report с архивом и расширенная проверка структуры пакета.
- Резервные копии по установкам, уникальные имена, SHA-256 manifest, восстановление с удалением новых файлов и журнал прерванного обновления.
- Cooldown Auto до сетевого запроса; DoT process identity, task names и IPv4/IPv6 DNS snapshot.
- Migration/rollback fixtures отделены от проверки подлинности; отдельные негативные tests для evidence.
- Реальные Windows DNS и interruption сценарии остаются в acceptance checklist.

## 0.7.3 — Безопасность runtime и стабилизация (2026-11-29)

- Проверяемая принадлежность winws и служб текущей установке во всех обновлённых runtime-командах.
- Общая блокировка updater и worker host, перечитывание конфигурации supervisor.
- Явные статусы ошибок отката и запуска; повреждённые состояния workers изолированы для диагностики.
- Полный npm lockfile, синхронизация метаданных и регрессионные тесты.
- Flowseal 1.10.3 и существующие стратегии не изменены.

## [Unreleased]

Пока нет изменений.

## [0.7.2] - 2026-11-10

### Service Matrix и управление процессами

- Worker записывает время запуска и путь executable вместе с PID, чтобы безопасно проверять принадлежность процесса перед остановкой.
- При неподтверждённом PID NexRoute блокирует остановку вместо риска завершить чужой процесс.
- Supervisor сериализует операции и запускается в единственном экземпляре на установку.
- Добавлен cooldown с ростом задержки при повторных failover и сбросом после трёх успешных проверок.
- Здоровые workers не затрагиваются сбоями соседних сервисов; отсутствие проверенной альтернативы фиксируется как отдельная ошибка.
- Непроверенные и INCONCLUSIVE-стратегии не выбираются для автоматического переключения.
- Анализатор отмечает общие домены и перекрывающиеся IPv4/IPv6 подсети, не отключая сервисы автоматически.
- В Diagnostic Core добавлены просмотр и управление процессами выбранного сервиса; безопасный экспорт содержит только агрегированные показатели.
- Исправлена передача аргументов winws для Windows PowerShell 5.1. Добавлены process-level и scope regression tests.

## [0.7.1] - 2026-11-10

### Strategy Lab и диагностика

- Рейтинг опирается на повторные HTTPS-замеры. DNS, TLS, ICMP, HLS, streaming и DPI-range учитываются как отдельная диагностика.
- Сертификат TLS теперь проверяется системным trust store; A/AAAA DNS работает на IPv4- и IPv6-only сетях.
- DPI-range не засчитывает HTTP 4xx, timeout и неполную передачу.
- Readiness видео требует HLS-сегмент, голосовой UDP помечен как не измеренный.
- Добавлен диагностический health summary и privacy-minimised ZIP/clipboard export с разрешёнными полями.
- В истории не сохраняются network identity и raw URL с токенами; сохранена совместимость схемы и rollback.
- Добавлены regression-тесты рейтинга и диагностики.

## [0.7.0] - 2026-11-10

### Strategy Manifest

- 21 специализированный DPI-профиль перенесён в `overlay/.service/strategy-manifest.json` с версией схемы и сохранением исходных stable IDs;
- добавлен строгий parser/validator параметров, режимов, SNI, TCP/UDP scopes, путей ресурсов и зависимостей от payload-файлов;
- поддержан прежний BAT-генератор без изменения команд `winws`;
- golden regression сравнивает каталог и байты BAT со зафиксированной реализацией 0.6.3;
- Builder и preview читают единые безопасные сведения о профилях, workers принимают stable ID как альтернативу имени BAT;
- в package patch report, strategy refresh report и validation report добавлены SHA-256 manifest и 21 profile digest;
- обновлены RU/EN документация, сайт, тесты версии и release contracts;
- Flowseal 1.10.3, 22 upstream-стратегии, 24 patch targets и Service Matrix не изменены.

## [0.6.6] - 2026-11-10

### Стабилизация

- синхронизированы актуальные README, RU/EN docs, website и release metadata;
- исправлены инструкции online/offline сборки и проверки release assets;
- в текущих материалах отражены Flowseal 1.10.3, 22 upstream-стратегии, 24 patch targets и 15 сервисных профилей;
- добавлены regression checks документации и updater 0.6.5 → 0.6.6;
- параметры DPI-стратегий, Service Matrix и pinned upstream сохранены.

### Совместимость

- classic Control Node 0.6.5, Strategy Lab, desktop tools, checksum, attestations и rollback сохранены;
- реальные ISP-сценарии не объявляются прошедшими по результатам synthetic CI.

## [0.6.5] - 2026-09-20

### Changed

- основной интерфейс возвращён к числовой и секционной логике NexRoute 0.2.2 без отката функциональности 0.6.4;
- добавлен новый одноцветный ASCII-логотип NEXROUTE и чёрно-красная палитра;
- пункт [12] Strategy Lab открывает новый classic-сценарий напрямую;
- расширенные функции 0.6.4 сохранены через Advanced Toolkit.

### Strategy Lab

- добавлены режимы проверки всех или выбранных стратегий;
- добавлен preflight для прав администратора, winws, WinDivert, сети и опционального curl;
- на каждый конфиг выполняются повторные DNS, TLS, HTTPS и ICMP проверки;
- добавлены streamed throughput, YouTube/media и DPI range checks;
- во время теста показываются OK/WARN/FAIL/SKIP, прогресс, раунд и детали измерений;
- JSON/CSV history и explainable ranking сохраняются, недостаточные данные остаются INCONCLUSIVE;
- после лаборатории восстанавливается исходная установленная стратегия.

### Release

- baseline остаётся Flowseal 1.10.3: 22 upstream-стратегии и 24 patch-targets;
- stable auto-update рассчитан на переход 0.6.4 → 0.6.5.

## [0.6.4] - 2026-09-20

### Changed

- обновлён upstream Flowseal с `1.10.0` до `1.10.3` с закреплённым SHA-256 официального архива;
- пакет и release contract расширены до 22 upstream-стратегий и 24 patch-targets;
- GameFilter переведён на совместимый формат `mode/tcp/udp` с сохранением пользовательских диапазонов портов и поддержкой старого формата;
- учтено upstream-переименование QUIC payload;
- Strategy Lab получил повторные наблюдения, стабильность, explainable ranking и privacy-safe evidence receipts;
- updater получил post-update health gate и forced rollback regression;
- GitHub Actions закреплены на проверенных commit SHA.

### Fixed

- исправлено падение Strategy Lab ranking при сериализации endpoint/protocol pass-rate коллекций;
- обновлены updater/package fixtures и validation contract под Flowseal 1.10.3.

### Release

- stable updater сохраняет контракт GitHub Releases и может предложить пользователям 0.6.3 обновление до опубликованной 0.6.4;
- release assets: ZIP, SHA-256, validation JSON и validation Markdown с artifact attestation.

## [0.6.3] - 2026-08-07

### Changed

- обновлены все 21 встроенная DPI-стратегия для Discord/YouTube failure mode, подтверждённого на проводной сети в Сибае;
- добавлены семейства `multisplit`, `multidisorder`, `fakedsplit`, `hostfakesplit` и `syndata`, разные split/fooling/sequence-overlap варианты;
- усилена обработка QUIC и Discord UDP;
- добавлены отдельные critical hostlist для Discord и YouTube;
- refresh применяется только во время release build и не переписывает установленные BAT при обычном runtime `Apply`;
- `.service/strategy-refresh-report.json` связывает before/after SHA-256 каждого из 21 профилей с обычным patch provenance.

### Validation

- добавлен fail-closed `Test-StrategyLab063Evidence.ps1` для семи критических Discord/YouTube целей и контрольных Google/Cloudflare targets;
- strategy-refresh кандидат прошёл полный repository/Pester/website/online/offline package CI;
- 7 августа 2026 года владелец проекта подтвердил успешное прохождение обязательных полевых проверок и разрешил stable release.

## [0.6.2] - 2026-08-04

### Fixed

- first-run diagnostics больше не обращается к отсутствующим свойствам старой схемы и не падает с `PropertyNotFoundException`;
- diagnostic report гарантированно предоставляет совместимые поля `administrator`, `runtime.zapret`, `network` и `conflicts[].detected`;
- `service.bat` и `nexroute.bat` открывают основной интерфейс после первой диагностики;
- заголовок консоли берётся из `.service/version.txt`, поэтому больше не показывает `NexRoute 0.5.0`;
- ручная проверка обновлений использует API-independent `nexroute-updater-entry.ps1`;
- GitHub API rate limit больше не выводится пользователю как сырая ошибка `Invoke-RestMethod`;
- stable release определяется через публичный `/releases/latest` endpoint с последовательными `Invoke-WebRequest`, `HttpWebRequest` и `curl.exe` fallback;
- если публичный endpoint недоступен, updater завершается понятной fail-closed ошибкой без перехода к rate-limited API.

### Validation

- online и offline ZIP проверяют first-run diagnostic compatibility;
- updater `Check` выполняется через deterministic `v0.6.2` fixture без обращения к `api.github.com`;
- package gate продолжает запускать `service.bat`, `nexroute.bat` и `nexroute-update.cmd` из пути с пробелами и кириллицей.

## [0.6.1] - 2026-08-04

### Fixed

- `service.bat` больше не передаёт PowerShell root-path с завершающим обратным слешем, повреждающим закрывающую кавычку Windows command line;
- `nexroute.bat`, `service.bat` и `nexroute-update.cmd` корректно запускаются из каталогов с пробелами и кириллицей;
- BAT/CMD launchers сохраняют реальный exit code вместо преждевременного `%ERRORLEVEL%` expansion внутри блоков;
- automatic update warning не ломает обычный запуск control node и не выполняется для служебных `--status`/`--lab` вызовов;
- `nexroute-update.cmd` получил детерминированный `--status` smoke mode для package validation.

### Validation

- Windows package gate копирует готовую сборку в путь `NexRoute 0.6.1 Hot Fix Тест ...` и реально запускает все три пользовательских launcher;
- regression gate отклоняет `GetFullPath`, `Illegal characters in path`, `MethodInvocationException`, `ArgumentException` и ненулевые exit codes.

## [0.6.0] - 2026-08-03

### Added

- isolated per-service `winws` workers with unique PID, log, strategy and filter scope;
- deterministic failover thresholds, cooldown, recovery and synthetic fault injection;
- IPv4-only, IPv6-only and dual-stack worker plans with explicit capability limitations;
- streamed multi-megabyte download measurements and HLS manifest/segment playback readiness;
- separate TCP/TLS and UDP transport-readiness results for Discord and Telegram;
- pinned transactional DNS-over-TLS resolver and platform-gated Windows DoH support;
- stable adapter identities, restart reconciliation and synthetic network-profile events;
- native Windows tray controller, notification fallback executable, Strategy Lab Dashboard and Validation Viewer;
- Windows `ToastGeneric` delivery with `ToastNotifier.Setting` checks and native balloon/legacy fallback;
- atomic notification history containing attempted channels and failure reasons;
- evidence-based conflict and repair wizard with backups, verification and rollback;
- validated Strategy Builder whose preview and launched worker share the same argv contract;
- portable GitHub artifact-attestation verifier without a preinstalled GitHub CLI;
- signed JSON and Markdown validation reports covering package identity, desktop self-tests and honest limitations;
- digest-matched local attestation receipt consumed by the Validation Viewer;
- detached update transaction and migration fixtures for `0.4.1 -> 0.6.0` and `0.5.0 -> 0.6.0`.

### Changed

- canonical repository, website and package version is now `0.6.0`;
- release assets now include ZIP, checksum and both validation report formats in one attestation;
- CI uses Node 24-based `actions/checkout@v6`, `actions/setup-node@v6` and `actions/upload-artifact@v7`;
- online and fully offline builds execute the same native desktop and notification delivery fixtures;
- imported validation JSON remains untrusted until a matching local verification receipt exists;
- hardware- and ISP-dependent capabilities are reported as `experimental` or `unsupported`, never synthetic success.

### Security

- updater verifies immutable release URLs, package checksum and all four attested subjects before installing validation evidence;
- wrong product/version, duplicate check IDs, unknown statuses and inconsistent `overallStatus` are rejected;
- failed required validation checks block release publication;
- notification policy denial and unknown `ToastNotifier.Setting` values fail closed to deterministic fallback;
- tampered, incomplete and offline attestation fixtures fail closed.

## [0.5.0] - 2026-08-02

### Added

- arrow-key `>[+]` control node without numeric menu input;
- confirmed one-action stable update installation and automatic restart;
- Strategy Lab scoring, sorting, history, comparison, recommendations and automatic failover;
- per-service strategies, tray controls, notifications and continuous availability monitoring;
- DNS/DoH/DoT management, network profiles, conflict checks, service repair and reset tools;
- backup selection, configuration export/import, custom profiles/strategies, logs, diagnostics and statistics;
- IPv6 CIDR, A/AAAA resolution and IPv6 readiness support.

### Changed

- English and Russian interface labels were fully renamed;
- automatic background checks never install without explicit `Y` confirmation.

## [0.4.1] - 2026-08-02

### Fixed

- пункт `[12] STRATEGY LAB` больше не падает с ошибками парсера в Windows PowerShell 5.1;
- `utils/test zapret.ps1` финализируется как UTF-8 с BOM, поэтому русские строки не превращаются в mojibake `Р…`;
- проверка готового ZIP подтверждает BOM и отсутствие синтаксических ошибок через `powershell.exe`;
- online и полностью offline release builds выполняют одинаковый regression test лаборатории.

## [0.4.0] - 2026-08-02

### Added

- production-ready многостраничный сайт в каталоге `website/`;
- Next.js App Router, React, TypeScript, Tailwind CSS, Motion и Lucide Icons;
- страницы Home, Features, Download, Docs, Security, FAQ, Changelog и кастомная 404;
- documentation layout с sidebar, mobile drawer, search, table of contents, code copy и Previous/Next;
- структурированная документация Getting Started, Service Matrix, Strategy Lab, Updates, Security, Diagnostics, Architecture и Compatibility;
- GitHub API integration для стабильного release, assets, даты, release notes, stars и forks;
- fallback-состояния без выдуманной версии при недоступности API;
- interactive HTML/CSS product mockups Service Matrix, Strategy Lab, update flow и route graph;
- SEO metadata, canonical URLs, Open Graph, Twitter cards, sitemap, robots, manifest и SoftwareApplication JSON-LD;
- инструкции запуска, сборки и Vercel deployment в `website/README.md` и `docs/WEBSITE.md`;
- отдельный website job в GitHub Actions для typecheck и production build.

### Changed

- repository contract теперь проверяет обязательные website routes, components, GitHub integration и отсутствие placeholder-кода;
- README и release metadata обновлены до NexRoute 0.4.0.

## [0.3.2] - 2026-08-02

### Added

- GitHub build provenance attestations для официального ZIP и соответствующего `.sha256` asset;
- self-verification обоих release assets через `gh attestation verify` до публикации GitHub Release;
- документация `docs/ATTESTATIONS.md`;
- Pester-контракт для attestation permissions, action version, subjects и порядка release-шагов.

### Security

- SHA-256 assets связывается с release workflow, репозиторием и source commit через Sigstore-backed attestation.

## [0.3.1] - 2026-08-01

### Added

- встроенный stable-updater;
- автоматическая проверка GitHub Releases с 24-часовым cooldown;
- ручной Update Center `nexroute-update.cmd`;
- полная резервная копия, rollback и сохранение пользовательского state;
- updater Pester fixtures и `docs/UPDATES.md`.

### Security

- draft/prerelease rejection, строгий checksum asset, официальный release path и mutex установки.

## [0.3.0] - 2026-08-01

### Added

- декларативный upstream manifest и locked Flowseal SHA-256;
- online/offline upstream resolution;
- `upstream-lock.json`, `patch-report.json` и воспроизводимый release pipeline;
- Pester-тесты path traversal, digest mismatch, missing files и local release proxy.

## [0.2.3] - 2026-08-01

### Added

- изолированные hostlist/IPSet и TCP/UDP группы каждого сервиса;
- Service Matrix state schema v2, strict ports/CIDR, 14-day last-known-good cache и privacy-safe Diagnostics;
- universal release scripts и workflow.

### Fixed

- общие домены больше не попадают одновременно во включённый и исключающий блок;
- предотвращён cross-product широких портов и адресов разных сервисов;
- повреждённое состояние восстанавливается безопасно.

## [0.2.2] - 2026-07-25

### Added

- Service Matrix schema v2;
- runtime-файлы сервисов;
- Strategy Lab probes;
- автоматическая переустановка активной стратегии;
- оформленные Game Filter и Update Watch;
- многоразмерная иконка NexRoute.

### Fixed

- SYNC HOSTS, сохранение пользовательских строк и исключение launcher из Strategy Lab.

## [0.2.1] - 2026-07-25

### Fixed

- malformed `-Root` в service actions;
- восстановлены аргументы PowerShell и classic Control Node UI.

## [0.2.0] - 2026-07-25

### Added

- матрица из 15 сервисных профилей;
- внутренние страницы и собственный значок NexRoute.

## [0.1.1] - 2026-07-25

### Fixed

- устранено повреждение русских строк в CMD;
- визуальный слой вынесен в ASCII-safe PowerShell renderer.

## [0.1.0] - 2026-07-25

### Added

- структура NexRoute;
- pinned baseline Flowseal 1.10.0;
- воспроизводимая сборка и SHA-256.
