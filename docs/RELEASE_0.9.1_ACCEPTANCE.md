# NexRoute 0.9.1 — критерии готовности релиза

## Автоматические gates

- [ ] Source validation, Pester, npm typecheck/build и release metadata tests.
- [ ] Windows PowerShell 5.1 / PowerShell 7 smoke, online/offline ZIP, CycloneDX inventory и нативные self-tests.
- [ ] Сопоставимые benchmark: три прогона на том же runner, новый writer быстрее по медиане, прежние лимиты сохранены; local worker start/stop/restart fixture.
- [ ] Четыре release assets, проверка attestations и связанный SHA-256.
- [ ] Pages автоматически пересобран после публикации.

Источник фактического результата — завершённые GitHub Actions, не этот template.

## Границы и ручная приёмка

- [ ] Реальные сетевые нагрузки, WinDivert recovery, миграция Windows 10/11 и восстановление после потери питания.
- [ ] Полная локализация, доступность, масштабирование и проверка desktop с живыми worker/legacy состояниями.
- [ ] Durable recovery Strategy Lab после принудительного завершения процесса, полное сохранение/восстановление workers и ACL.

## Assets

NexRoute-0.9.1-win-x64.zip
NexRoute-0.9.1-win-x64.zip.sha256
NexRoute-0.9.1-validation.json
NexRoute-0.9.1-validation.md
