# 🔄 Безопасные обновления NexRoute 0.9.3

NexRoute использует stable-only updater с checksum, portable artifact-attestation verification, in-place replacement с журналом восстановления, post-update health policy и automatic rollback.

## Required release assets

Для версии `X.Y.Z` updater требует ровно четыре связанных файла:

```text
NexRoute-X.Y.Z-win-x64.zip
NexRoute-X.Y.Z-win-x64.zip.sha256
NexRoute-X.Y.Z-validation.json
NexRoute-X.Y.Z-validation.md
```

Release отклоняется, если отсутствует хотя бы один asset, URL не указывает на official version-specific GitHub Release path или tag/version не совпадают.

## Verification flow

До изменения установки updater выполняет:

1. stable-only metadata validation;
2. rejection draft/prerelease;
3. exact asset-name and official version-specific URL validation;
4. download или controlled local copy четырёх assets;
5. SHA-256 comparison checksum и ZIP;
6. portable attestation verification каждого subject с repository/signer constraints;
7. validation JSON schema check;
8. product/version/status/check IDs consistency check;
9. распаковку, проверку структуры и сверку ведомости CycloneDX для пакетов от 0.9.0,
10. проверку обязательных файлов, количества 22 upstream-стратегий и 24 patch records.

Tampered checksum, missing asset, mutable URL, failed attestation или invalid signed JSON завершают flow до установки.

## Portable verifier

Заранее установленный GitHub CLI не требуется. Для обращения к GitHub attestation API может потребоваться действующая авторизация GitHub CLI; если проверка недоступна, установка отменяется. NexRoute использует pinned portable GitHub CLI archive с committed SHA-256.

Verifier:

- устанавливается в integrity-checked cache;
- отклоняет ZIP path traversal;
- переустанавливается при изменении cached executable;
- проверяет package, checksum, validation JSON и validation Markdown;
- ограничивает repository и signer `Onmaynec/NexRoute`.

## Attestation receipt

После успешной проверки updater атомарно устанавливает:

```text
.service/release-validation.json
.service/release-validation.md
.service/release-validation.json.attestation-receipt.json
```

Receipt содержит report SHA-256, repository, release version, verifier identity, source asset и список verified subjects.

Validation Viewer доверяет report только когда receipt помечен verified и `reportSha256` совпадает с текущим JSON. Простое копирование JSON не создаёт trusted state.

## Update transaction

Установщик сериализует изменения одной установки между сеансами Windows. После проверки четырёх файлов релиза он сверяет каждую запись CycloneDX с распакованным ZIP. Сверка охватывает имя, размер и SHA-256, отсутствующие и лишние файлы, повторяющиеся имена и ссылки. Ведомость не содержит хеш самой себя. Её защищает аттестация всего архива.

Перед остановкой процессов установщик сохраняет полную резервную копию, пользовательские файлы и журнал `pending-update.json` в отдельном каталоге установки внутри `NexRoute-backups`. После успешного копирования установщик возвращает настройки и работающие процессы, проверяет их состояние и удаляет журнал. Пользовательские файлы включают снимки DNS в `.service/dns-backups`.

<a id="recovery"></a>
## Если обновление прервалось

Закройте NexRoute. Сохраните обе папки на прежних местах. В PowerShell из каталога установки запустите команду ниже. При наличии журнала режим `Status` сначала выполняет восстановление. Это может изменить файлы и состояние процессов.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\.service\nexroute-updater.ps1 -Mode Status -Root . -Json
```

| Фаза журнала | Что сделает установщик |
| --- | --- |
| `stopping` | Проверит версии и копию, попытается вернуть только прежде работавшие процессы. Файлы установки останутся на месте. |
| `replacing` или старый журнал без фазы | Проверит копию, вернёт исходное дерево и запустит прежние процессы. Файлы, созданные после снимка, могут быть удалены. |
| Неизвестная фаза или ошибка проверки | Остановит восстановление и оставит журнал для разбора. |

При отказе проверки сохраните журнал, каталог копии и соседний JSON с хешами. Не удаляйте журнал и не подменяйте копию данными другой установки. Для ручного восстановления сначала скопируйте новые пользовательские данные отдельно, затем распакуйте проверенный релиз в другую папку. Не переносите PID и состояние запущенных процессов.

Эти проверки доступны после установки обновлённого кода. Переход на 0.9.3 выполняет установщик исходной версии. Механизм рассчитан на прерывание процесса при доступном коде установщика и читаемой копии. Повреждение диска и потеря питания требуют отдельной проверки.

## Automatic rollback

Ошибки загрузки, checksum, attestation, структуры и extraction останавливают update до изменения файлов. После начала замены rollback запускается при:
- file replacement failure;
- невозможности запуска новой control node;
- failed post-update health policy.

Rollback восстанавливает точный backup и запускает предыдущую версию. Automated migration fixtures покрывают:

```text
0.4.1 -> 0.6.0
0.5.0 -> 0.6.0
0.6.4 -> 0.6.5
0.6.5 -> 0.6.6
0.6.6 -> 0.7.0
0.7.0 -> 0.7.1
0.7.1 -> 0.7.2
0.7.2 -> 0.7.3
```

## Переход 0.7.0 → 0.7.1

Обновляются Strategy Lab, TLS validation и privacy-safe diagnostic export. Локальные BAT, пользовательские списки и сохранённая история не переписываются. Если установка нового пакета не проходит health check, действует прежний transactional rollback.

## Переход 0.7.1 → 0.7.2

Новые worker state files включают process identity. Если активный процесс запущен старым кодом и содержит только PID, NexRoute не завершает его без проверки. После ручной остановки старого supervisor и workers можно применить текущую конфигурацию и получить новые identity fields. Обновление сохраняет Service Matrix state, пользовательские списки и историю, а при сбое установки действует transactional rollback.

## Переход 0.7.2 → 0.7.3

Перед обновлением закройте старый runtime и убедитесь, что другие установки winws не запущены: код 0.7.2 не содержит новых проверок принадлежности. С версии 0.7.3 updater и worker host разделяют блокировку изменения runtime; сбой отката регистрируется как `rollback-failed`, а сбой запуска восстановленной версии — как `launch-failed`.

## Переход 0.7.3 → 0.7.4

Старые updater не обеспечивают обязательную аттестацию. Для первого перехода остановите старый runtime, вручную проверьте четыре release assets и распакуйте новый релиз отдельно. Старые общие backups не импортируются автоматически — это преднамеренная защита от cross-installation rollback.

## Автоматический режим

Auto update включается через `CHECK UPDATES` или `nexroute-update.cmd`.

`nexroute.bat` выполняет pre-launch check с 24-часовым cooldown. Network failure записывается в state, но не блокирует запуск текущей версии.

```text
.service/update-state.json
```

Установка не выполняется без явного пользовательского подтверждения.

## Ручной Update Center

```text
nexroute-update.cmd
```

Доступны действия:

- включить/выключить automatic checks;
- проверить stable release;
- установить verified update;
- откатиться к последнему backup.

## Сохраняемые данные

Updater сохраняет:

- `.service/language.txt`;
- `.service/services-state.json`;
- `.service/update-state.json`;
- `.service/ui-settings.json`;
- Strategy Lab и operational history;
- verified caches;
- local backup metadata;
- пользовательские domain/IPSet files;
- user-managed lists и enabled flags.

## Резервные копии

```text
NexRoute-backups/<installation-id>/
```

Хранятся последние четыре backup sets. Перед manual rollback создаётся safety copy текущей installation.

## Trust boundary

Checksum подтверждает целостность ZIP относительно checksum asset. Artifact attestation связывает четыре digests с repository workflow и source commit. Validation report показывает автоматические доказательства и ограничения. Эти механизмы не являются Windows Authenticode code signing отдельных binaries.

## Переход 0.7.4 → 0.8.0

Используйте updater 0.7.4 с проверкой четырёх аттестованных assets; перед запуском обновления завершите runtime, сохраните настройки и не переносите PID-файлы. Перестройте Service Matrix и повторите Strategy Lab. Старые отчёты остаются историей.
