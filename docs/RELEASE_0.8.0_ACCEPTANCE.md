# NexRoute 0.8.0 — критерии готовности релиза

## Автоматические gates

- [ ] Source validation, Pester runtime tests, npm typecheck/build.
- [ ] Windows PowerShell 5.1 / PowerShell 7 smoke, сборка ZIP, launcher and updater fixtures.
- [ ] Четыре release assets и проверка attestations, связанный SHA-256.

Для релиза source of truth — завершённые GitHub Actions, а не отметки в этом template.

## Runtime regressions

- Исчерпание бюджета failover, повтор неудачного start, отказ применения устаревшего probe.
- Сохранение повреждённого файла при остановке соседей, компенсация ошибки регистрации.
- Reject stale/future/foreign Lab evidence, совпадение полного scheduled task action.

## Отдельная ручная приёмка (не подтверждена CI)

- [ ] Миграция живой установки 0.7.4, повторный вход Windows и несколько установок.
- [ ] Реальные DNS IPv4/IPv6 и откат работающего DoT.
- [ ] WinDivert и Service Matrix в разных сетях, реальные пересечения и конкурентные операции.
- [ ] Принудительный сбой питания при обновлении, операционные ACL, длительная нагрузка.

## Assets

NexRoute-0.8.0-win-x64.zip
NexRoute-0.8.0-win-x64.zip.sha256
NexRoute-0.8.0-validation.json
NexRoute-0.8.0-validation.md
