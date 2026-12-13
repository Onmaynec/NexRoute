<div align="center">

# NexRoute 🧭

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?logo=windows)](docs/COMPATIBILITY.md)
[![Flowseal baseline](https://img.shields.io/badge/Flowseal-1.10.3-6f42c1)](docs/UPSTREAM.md)
[![Version](https://img.shields.io/badge/version-0.9.3-24e1d6)](.service/version.txt)

**Локальная Windows-система управления стратегиями обхода DPI с изолированными сервисными workers, проверяемыми обновлениями и честным release validation.**

[Website source](website/README.md) · [English](docs/README_EN.md) · [Сервисы](docs/SERVICES.md) · [Обновления](docs/UPDATES.md) · [Attestations](docs/ATTESTATIONS.md) · [Upstream](docs/UPSTREAM.md) · [Архитектура](docs/ARCHITECTURE.md) · [Сборка](docs/RELEASES.md) · [Strategy Manifest](docs/STRATEGY_MANIFEST.md)

> **Запуск:** скачайте и полностью распакуйте ZIP из [GitHub Releases](https://github.com/Onmaynec/NexRoute/releases/latest), затем запустите `nexroute.bat` из распакованной папки. Каталог `overlay` — исходные файлы для сборки: в нём нет движка, версионированного runtime и стратегий.

</div>

> [!IMPORTANT]
> NexRoute не является VPN, прокси или средством анонимизации. Проект локально управляет `winws` и WinDivert, не меняет публичный IP-адрес и применяет выбранные стратегии только к трафику включённых сервисов.

## NexRoute 0.9.3 — Update Integrity & Recovery

Установщик проверяет каждый файл распакованного пакета до замены. Журнал сохраняется до остановки процессов. Если обновление оборвалось, следующий запуск установщика определит, нужно ли возвращать файлы из резервной копии. [Как проверить состояние и восстановить установку](docs/UPDATES.md#recovery).

[Release notes](.github/release-notes/v0.9.3.md) · [Acceptance](docs/RELEASE_0.9.3_ACCEPTANCE.md).

## NexRoute 0.9.2 — DNS Recovery & Task Isolation

При неудачной смене DNS-over-TLS NexRoute отдельно проверяет восстановление прежнего резолвера, настроек адаптеров и задачи автозапуска. Если откат неполный, откройте `.service/dot/transaction.json` и проверьте поле `recovery`. [Как восстановить DNS](docs/DNS_RECOVERY.md).

[Release notes](.github/release-notes/v0.9.2.md) · [Acceptance](docs/RELEASE_0.9.2_ACCEPTANCE.md).

## NexRoute 0.9.1 — Performance & Stability

Ускорена запись управляемых JSONL без снятия лимитов и блокировок. Tray и Dashboard используют одинаковый проверяемый runtime status, включая неизвестный или чужой экземпляр, и RU/EN для основных элементов. Strategy Lab отказывается от экспериментов с активными/непроверенными workers и не переустанавливает остановленную службу при восстановлении.

[Release notes](.github/release-notes/v0.9.1.md) · [Acceptance](docs/RELEASE_0.9.1_ACCEPTANCE.md).

## NexRoute 0.9.0 — Quality & Observability

Strategy Lab выполняет пять раундов по одной фиксированной матрице HTTPS, меняет порядок целей, проверяет полноту и показывает описательные интервалы неопределённости; старый или изменившийся контекст не допускается к рекомендациям. Введены лимиты управляемых JSONL и истории Lab, инвентаризация всех файлов ZIP и регулярный аудит npm. Pages пересобирается после успешного релиза.

[Release notes](.github/release-notes/v0.9.0.md) · [Acceptance](docs/RELEASE_0.9.0_ACCEPTANCE.md).

## NexRoute 0.8.0 — Runtime Architecture

Supervisor ограничивает число последовательных failover до трёх, повторяет неудачный запуск с backoff, отбрасывает устаревшие сетевые проверки и изолирует повреждённые состояния. Рабочие фильтры проверяются перед запуском. Strategy Lab допускает только актуальные результаты для рекомендаций. Задачи tray и workers проверяют принадлежность установке.

[Release notes](.github/release-notes/v0.8.0.md) · [Acceptance](docs/RELEASE_0.8.0_ACCEPTANCE.md).

## NexRoute 0.7.4 — Critical Safety Hotfix

Обновления проверяют четыре аттестованных release assets, связь отчёта с SHA-256 архива и структуру пакета до замены файлов. Резервные копии изолированы по установке, проверяются по manifest; незавершённое обновление оставляет журнал восстановления. Автоматическая проверка учитывает cooldown до сетевых запросов. DNS resolver проверяет принадлежность процесса; snapshots различают IPv4/IPv6 и режимы DNS.

**Переход с 0.7.3 и более ранних версий:** старый updater ещё не гарантирует эти проверки. Остановите старый runtime и вручную проверьте четыре assets, затем распакуйте релиз отдельно. Не переносите старые PID/state файлы. Проверка реальных сетей и принудительного завершения процесса остаётся отдельным acceptance gate.

[Release notes](.github/release-notes/v0.7.4.md) · [Acceptance](docs/RELEASE_0.7.4_ACCEPTANCE.md).

## NexRoute 0.7.3 — Безопасность runtime и стабилизация

Updater, Tray, legacy-команды и Strategy Lab используют общую проверку принадлежности процессов и служб текущей установке. Ошибки отката и запуска имеют отдельные статусы. Supervisor перечитывает конфигурацию и не прекращает работу из-за повреждения одного worker state. Версии документации и сайта синхронизированы, зависимости сайта закреплены lockfile.

Перед переходом с 0.7.2 остановите его процессы штатно и убедитесь, что другие установки winws не запущены: старый updater ещё не содержит новой защиты. Безопасная альтернатива — распаковать проверенный 0.7.3 в отдельную папку с закрытым runtime.

Документы: [безопасность runtime](docs/RUNTIME_SAFETY_073.md), [release notes](.github/release-notes/v0.7.3.md), [acceptance](docs/RELEASE_0.7.3_ACCEPTANCE.md).

## NexRoute 0.7.2 — Service Matrix и управление процессами

В этой версии переработал жизненный цикл отдельных процессов winws. Перед остановкой worker проверяется не только PID, но и время запуска и путь executable. Появилась защита от второго supervisor, cooldown для повторных переключений и адресные команды для одного сервиса.

Service Matrix показывает возможные пересечения доменных фильтров и IPv4/IPv6 подсетей, включая ситуацию неполного анализа. В диагностическом центре можно увидеть статус workers, PID, поколение запуска, число неудач и вручную запустить, остановить или перезапустить отдельный сервис.

Проверенные стратегии используются в failover; варианты INCONCLUSIVE не становятся автоматическими fallback. Flowseal 1.10.3, 22 upstream-стратегии, 24 patch-targets и пользовательские BAT не менялись.

Документы: [Worker Runtime 0.7.2](docs/WORKER_RUNTIME_072.md), [release notes](.github/release-notes/v0.7.2.md), [acceptance](docs/RELEASE_0.7.2_ACCEPTANCE.md).

## NexRoute 0.7.1 — Strategy Lab и диагностика

В 0.7.1 разделил HTTPS-рейтинг и вспомогательную диагностику, чтобы успешный DNS/TLS больше не скрывал неработающий HTTP. Добавил корректную проверку TLS-сертификатов, A/AAAA DNS, DPI-range и осторожные признаки готовности мультимедиа. Без достаточных измерений вывод остаётся **INCONCLUSIVE**, а не выдуманной рекомендацией.

В диагностическом центре появилась сводка состояния и рекомендации. ZIP и отчёт для буфера обмена теперь содержат только разрешённые статусы и счётчики: без сырых логов, IP, DNS, SSID, локальных путей и URI с токенами.

Flowseal 1.10.3, 22 стратегии, 24 patch-targets и 15 Service Matrix profiles сохранены. Старые BAT и история не переписываются.

Подробнее: [Strategy Lab и диагностика](docs/STRATEGY_LAB_DIAGNOSTICS.md), [release notes](.github/release-notes/v0.7.1.md), [acceptance](docs/RELEASE_0.7.1_ACCEPTANCE.md).

## NexRoute 0.7.0 — Strategy Manifest

21 специализированный профиль NexRoute перенесён из исходного кода в версионированный `strategy-manifest.json`. Сборка использует единый проверяемый каталог вместо PowerShell-литералов.

- строгая schema v1: stable ID, отображаемое имя, family, TCP/UDP scopes, SNI, повторения, split/fooling, payloads и list references;
- запрещены неизвестные поля, режимы, небезопасные пути и несовместимые параметры;
- генератор формирует те же BAT-байты, что и 0.6.3; golden regressions сравнивают все 21 профилей с исходной реализацией;
- пакет и отчёты записывают SHA-256 manifest и каждого профиля; release validation включает эти hashes;
- Strategy Builder показывает встроенные профили как read-only, preview отображает их ID, workers понимают stable ID;
- прежний Flowseal 1.10.3, 22 стратегии, 24 patch-targets, Service Matrix и безопасный updater сохранены;
- установленные пользовательские BAT-файлы не перезаписываются при обычном runtime Apply.

Документы: [Strategy Manifest](docs/STRATEGY_MANIFEST.md), [release notes](.github/release-notes/v0.7.0.md), [acceptance](docs/RELEASE_0.7.0_ACCEPTANCE.md).

## NexRoute 0.6.6 — Стабилизация

В 0.6.6 синхронизированы действующие инструкции, сайт и metadata с release contract. Добавлены тесты документации и обновления с версии 0.6.5.

- Flowseal 1.10.3, 22 upstream-стратегии, 24 patch targets и 15 Service Matrix profiles сохранены;
- classic UI, Strategy Lab, workers и native tools работают на прежней основе;
- исправлены устаревшие версии в командах сборки и проверке release assets;
- добавлены regression checks для документации и updater migration/rollback;
- параметры сетевых стратегий не изменяются.

Подробности: [release notes](.github/release-notes/v0.6.6.md), [acceptance](docs/RELEASE_0.6.6_ACCEPTANCE.md).

## NexRoute 0.6.5 — Classic UI + Strategy Lab 🟥

Версия `0.6.5` возвращает удобную консольную компоновку 0.2.2 поверх функциональности 0.6.4.

- числовое главное меню `[01] … [00]` вместо обязательной навигации стрелками;
- новый одноцветный красный ASCII-логотип NEXROUTE;
- чёрно-красная тема с зелёными успешными состояниями и жёлтыми предупреждениями;
- `[12] STRATEGY LAB` умеет проверить все или выбранные конфиги;
- Strategy Lab показывает preflight, DNS, TLS, HTTPS, ping/loss/jitter, throughput, media и DPI range checks прямо во время теста;
- repeated observations и explainable ranking 0.6.4 сохранены;
- неоднозначные результаты остаются `INCONCLUSIVE`;
- Flowseal 1.10.3, 22 стратегии, 24 patch-targets, Service Matrix и secure updater сохранены;
- stable auto-update поддерживает переход `0.6.4 → 0.6.5`.

Подробности: [release notes](.github/release-notes/v0.6.5.md) и [release acceptance](docs/RELEASE_0.6.5_ACCEPTANCE.md).

## NexRoute 0.6.4 — Flowseal 1.10.3 и hardening 🧭

Версия `0.6.4` обновляет функциональную основу до Flowseal `1.10.3` и завершает hardening Strategy Lab, updater и release pipeline без изменения визуального дизайна.

- 22 upstream-стратегии и 24 отслеживаемых patch-targets;
- новый `general (ALT13).bat` с NexRoute runtime hooks;
- совместимость GameFilter с `mode/tcp/udp` и сохранение TCP/UDP ranges;
- актуальное имя `quic_initial_4pda_to.bin`;
- explainable Strategy Lab ranking и исправление PowerShell regression;
- privacy-safe field evidence receipts;
- post-update health check и rollback;
- SHA-pinned GitHub Actions;
- stable auto-update с 0.6.3 через обычный GitHub Release `v0.6.4`.

Подробности: [release notes](.github/release-notes/v0.6.4.md) и [release acceptance](docs/RELEASE_0.6.4_ACCEPTANCE.md).

## NexRoute 0.6.3 — Discord and YouTube strategy refresh 🧭

Версия `0.6.3` обновляет все 21 встроенную DPI-стратегию для полевого сценария, где Discord и YouTube отвечали на ping, но HTTP/TLS блокировались.

- 21 уникальный профиль вместо одинакового поведения;
- семейства `multisplit`, `multidisorder`, `fakedsplit`, `hostfakesplit` и `syndata`;
- дополнительные split/fooling/sequence-overlap варианты;
- усиленная обработка QUIC и Discord UDP;
- отдельные critical hostlist для Discord и YouTube;
- build-only refresh без перезаписи установленных BAT при обычном runtime `Apply`;
- SHA-256 provenance для каждой обновлённой стратегии;
- формализованный Strategy Lab live-gate для семи критических целей и контрольных Google/Cloudflare targets;
- strategy-refresh кандидат прошёл полный CI, а 7 августа 2026 года владелец подтвердил успешные обязательные полевые проверки и разрешил stable release.

Подробный критерий: [docs/RELEASE_0.6.3_ACCEPTANCE.md](docs/RELEASE_0.6.3_ACCEPTANCE.md).

## NexRoute 0.6.2 — Hot Bug Fix 🩹

Версия `0.6.2` исправляет два дефекта первого пользовательского запуска версии `0.6.1`.

- first-run diagnostics больше не обращается к отсутствующим полям старой схемы отчёта;
- `service.bat` и `nexroute.bat` не завершаются с `PropertyNotFoundException` до открытия меню;
- заголовок окна берётся из `.service/version.txt` и показывает актуальную версию;
- ручной updater больше не переходит на rate-limited GitHub API;
- stable release определяется через публичный `/releases/latest` endpoint с несколькими Windows-compatible fallback;
- online/offline CI проверяет diagnostic compatibility и API-free update resolution внутри готового ZIP.

## NexRoute 0.6.1 — Hot Bug Fix 🩹

Версия `0.6.1` исправляет критическую ошибку запуска официального Windows-пакета `0.6.0`.

- `service.bat` больше не передаёт `%~dp0` с завершающим `\` внутри кавычек;
- `nexroute.bat`, `service.bat` и `nexroute-update.cmd` работают из папок с пробелами и кириллицей;
- launchers корректно возвращают фактический exit code;
- automatic update warning не прерывает обычный запуск интерфейса;
- Windows CI реально запускает все три entry point из каталога `NexRoute 0.6.1 Hot Fix Тест <guid>`.

Полный функциональный baseline остаётся от версии 0.6.0 и описан ниже.

## NexRoute 0.6.0 🚀

Версия `0.6.0` переводит проект от набора деклараций к проверяемому production-контракту.

### Изолированный runtime и failover

- каждый включённый сервис может работать в отдельном `winws` worker с собственными PID, логом, стратегией и filter scope;
- пересекающиеся WinDivert scopes отклоняются до запуска;
- остановка или сбой одного сервиса не завершает остальные workers;
- failover использует consecutive-failure/recovery thresholds, cooldown и maximum-switch limits;
- synthetic healthy/degraded/failed probes проверяют переключение без зависимости от интернета;
- история workers и failover восстанавливается после перезапуска control node.

### Strategy Lab и измерения

- download probe реально передаёт многомегабайтный payload и считает bytes, elapsed time и Mbps;
- YouTube readiness проверяет HLS manifest, variant playlist и media segment;
- Discord и Telegram разделяют TCP/TLS reachability и UDP transport readiness;
- HTTP latency не называется качеством звонка или MOS;
- нативный Dashboard читает ту же историю Strategy Lab, поддерживает фильтры, zoom, темы и accent colors.

### DNS, adapters и IPv6

- DoH используется только когда Windows предоставляет соответствующий platform capability;
- DoT при первом включении загружает закреплённую версию dnsproxy, проверяет SHA-256 архива и сохраняет снимок DNS перед переключением,
- Ethernet/Wi-Fi и public/private profiles сопоставляются по стабильным adapter identities;
- IPv4-only, IPv6-only и dual-stack worker plans проверяются отдельными synthetic fixtures;
- live ISP и hardware-dependent возможности остаются `experimental` или `unsupported`, пока нет реального machine evidence.

### Нативные Windows-инструменты

- `NexRoute.Tray.exe` — single-instance tray controller со startup registration и recovery paths;
- `NexRoute.Notifier.exe` — deterministic native balloon fallback;
- Windows notification broker сначала использует `ToastGeneric`, проверяет `ToastNotifier.Setting`, затем переходит на native balloon и legacy/console fallback;
- `NexRoute.Dashboard.exe` отображает Strategy Lab history;
- `NexRoute.Validation.exe` показывает signed release checks и ограничения;
- `nexroute-validation.cmd` открывает Validation Viewer напрямую;
- tray-меню содержит `Open Validation Report`.

### Безопасное редактирование, ремонт и обновление

- conflict wizard отделяет evidence-backed findings от предположений;
- firewall, VPN, WinDivert, route, DNS, adapter и service repairs создают backup и имеют rollback contract;
- неизвестные security products не объявляются совместимыми;
- Strategy Builder валидирует filters, ports, desync modes, repeats, fake payloads и list files;
- preview и запускаемый worker используют один и тот же argv contract;
- updater выполняет detached transaction, сохраняет пользовательские данные и автоматически откатывает failed health check;
- migration fixtures покрывают `0.4.1 -> 0.6.0`, `0.5.0 -> 0.6.0`, `0.6.0 -> 0.6.1` и `0.6.1 -> 0.6.2`.

Подробный production-hardening критерий: [docs/RELEASE_0.6.0_ACCEPTANCE.md](docs/RELEASE_0.6.0_ACCEPTANCE.md).

## Проверяемый релиз 🔏

Для версии 0.9.3 публикуются четыре связанных asset:

```text
NexRoute-0.9.3-win-x64.zip
NexRoute-0.9.3-win-x64.zip.sha256
NexRoute-0.9.3-validation.json
NexRoute-0.9.3-validation.md
```

Все четыре файла входят в одну GitHub artifact attestation. Portable verifier проверяет immutable release URLs, SHA-256 package и attestation каждого subject. После успешной проверки validation report и digest-matched receipt атомарно устанавливаются в `.service`.

Дополнительная ручная проверка:

```powershell
gh attestation verify .\NexRoute-0.9.3-win-x64.zip --repo Onmaynec/NexRoute
gh attestation verify .\NexRoute-0.9.3-win-x64.zip.sha256 --repo Onmaynec/NexRoute
gh attestation verify .\NexRoute-0.9.3-validation.json --repo Onmaynec/NexRoute
gh attestation verify .\NexRoute-0.9.3-validation.md --repo Onmaynec/NexRoute
```

Validation Viewer не доверяет импортированному JSON автоматически. До появления matching local receipt документ отображается как `attestation-not-verified`. Wrong product/version, duplicate check IDs, неизвестные статусы и несогласованный `overallStatus` отклоняются.

Подробности: [docs/ATTESTATIONS.md](docs/ATTESTATIONS.md).

## Быстрый старт 🪟

1. Скачайте ZIP, `.sha256` и оба validation report из одного GitHub Release.
2. Проверьте assets через встроенный portable verifier или `gh attestation verify`.
3. Полностью распакуйте архив в новую папку.
4. Запустите `NexRoute.lnk`, `nexroute.bat` или `service.bat` от имени администратора.
5. Выберите стратегию и настройте `[14] SERVICE MATRIX`.
6. Запустите `[12] STRATEGY LAB` для сравнения стратегий.
7. Используйте tray для service actions, Dashboard и Validation Viewer.
8. Настройте обновления через `[6] CHECK UPDATES` или `nexroute-update.cmd`.

Не запускайте BAT/CMD-файлы непосредственно из ZIP.

## Service Matrix v2 🧩

Матрица содержит 15 профилей: YouTube, Discord, ChatGPT, FaceTime, Snapchat, Viber, Signal, X, Instagram, Facebook, Telegram, LinkedIn, TikTok, WhatsApp и CaseBattle.

Для каждого профиля описаны `domains`, `testTargets`, `tcpPorts`, `udpPorts`, `resolveHosts`, `ipCidrs` и `ipSources`. Каждая из 21 реальной стратегии получает отдельные доменные и IP-фильтры TCP/UDP.

Runtime-файлы:

```text
lists/list-services-enabled.txt
lists/ipset-services-user.txt
lists/list-service-<service>.txt
lists/ipset-service-<service>.txt
.service/services-runtime.cmd
.service/ip-source-status.json
```

## Безопасное обновление 🔄

NexRoute содержит stable-only updater:

- `nexroute.bat` выполняет automatic update check с 24-часовым cooldown;
- установка требует явного подтверждения пользователя;
- draft и prerelease releases отклоняются;
- updater требует точные asset names, checksum и attestation verification;
- latest stable version определяется без обязательного обращения к rate-limited GitHub API;
- перед replacement создаётся backup;
- язык, Service Matrix state, caches и пользовательские lists сохраняются;
- failure during verification, extraction, replacement, launch или health check вызывает rollback;
- состояние хранится в `.service/update-state.json`;
- последние четыре backup-набора сохраняются в `NexRoute-backups`.

Подробности: [docs/UPDATES.md](docs/UPDATES.md).

## Воспроизводимая сборка 🧾

NexRoute использует immutable Flowseal `1.10.3` archive с locked SHA-256.

В package создаются:

```text
.service/upstream-manifest.json
.service/upstream-lock.json
.service/patch-report.json
NEXROUTE_BUILD_INFO.txt
```

Онлайн-сборка через предварительно проверенный cache:

```powershell
pwsh ./scripts/Build-Release.ps1 `
  -Version 0.9.3 `
  -OutputDirectory ./artifacts `
  -UpstreamCachePath ./cache/zapret-discord-youtube-1.10.3.zip
```

Полностью offline rebuild:

```powershell
pwsh ./scripts/Build-Release.ps1 `
  -Version 0.9.3 `
  -OutputDirectory ./artifacts-offline `
  -UpstreamArchive ./cache/zapret-discord-youtube-1.10.3.zip
```

Offline package обязан использовать тот же upstream digest, 24 tracked patch targets, 22 strategies и 15 service profiles.

## Diagnostics 🩺

Privacy-safe отчёт:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .service\nexroute-services.ps1 `
  -Mode Diagnostics `
  -Root .
```

Отчёт содержит версию, ID включённых сервисов, количество runtime-записей, статусы IP sources, hashes runtime-файлов, Windows/PowerShell и состояние службы. Имена пользователей, содержимое пользовательских списков и внешние пути не включаются.

## Сайт 🌐

Исходный код официального сайта находится в `website/`.

```bash
cd website
cp .env.example .env.local
npm install
npm run dev
```

Production validation выполняет TypeScript typecheck и Next.js build.

## Системные требования

- Windows 10 x64 или Windows 11 x64;
- Windows PowerShell 5.1+;
- права администратора для установки и управления WinDivert/service runtime;
- `curl.exe` для отдельных Strategy Lab probes и как третий fallback updater resolver;
- доступ к GitHub Releases для online updates;
- подписанная Windows desktop session для проверки интерактивных tray, toast и Dashboard behaviors.

## CI и release gate ✅

Pull request gate проверяет:

- PowerShell AST parsing;
- Pester behavioral acceptance suite;
- website typecheck и production build;
- pinned upstream SHA-256 и 24 patch targets;
- online package build и extraction self-test;
- полностью offline rebuild и повторный self-test;
- native tray, notifier, Dashboard и Validation Viewer assemblies;
- notification channels `windows-toast -> native-balloon`;
- validation trust states `attestation-not-verified -> attestation-receipt-matched`;
- first-run diagnostic compatibility для schemaVersion 3;
- API-free stable update resolution;
- фактический запуск `service.bat`, `nexroute.bat` и `nexroute-update.cmd` из пути с пробелами и кириллицей;
- package SHA-256, report consistency и updater rollback fixtures.

Release workflow дополнительно создаёт JSON/Markdown validation report, подписывает четыре assets, проверяет attestations и только после этого создаёт GitHub Release.

## Честные ограничения ⚠️

Автоматизация не доказывает:

- эффективность обхода DPI у конкретного ISP без отдельного полевого теста;
- реальный interactive toast в пользовательской Windows session;
- Dashboard mouse/theme rendering на каждом Windows build;
- физические Ethernet/Wi-Fi transitions;
- live DoH routing на целевом adapter;
- полный IPv6 bypass в сети пользователя.

Эти пункты остаются `experimental` или `unsupported` в signed validation report. Locked upstream, checksum и GitHub provenance защищают целостность и происхождение сборки, но не являются Windows Authenticode-подписью издателя.

## Лицензирование ⚖️

Собственный код, сайт и документация NexRoute распространяются по MIT. Flowseal, zapret и WinDivert сохраняют собственные лицензии и уведомления. См. [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Автор 👤

**Onmaynec** — [@Onmaynec](https://github.com/Onmaynec)

---

**NexRoute 0.9.3** · Baseline: **Flowseal 1.10.3** · Windows 10/11 x64
