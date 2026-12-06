# NexRoute 0.9.0 — критерии готовности релиза

## Автоматические gates

- [ ] Source validation, Pester, npm typecheck/build и metadata tests.
- [ ] Windows PowerShell 5.1 / PowerShell 7 smoke, online/offline ZIP, проверка CycloneDX inventory.
- [ ] Четыре release assets и проверка attestations, связанный SHA-256.
- [ ] Pages автоматически пересобран после публикации.

Источник фактического результата — завершённые GitHub Actions, не этот template.

## Границы и ручная приёмка

- [ ] Живая миграция 0.8.0, восстановление после сбоя питания, DNS rollback и ACL.
- [ ] Измерение настоящей сетевой нагрузки и восстановления WinDivert в разных сетях.
- [ ] Проверка доступности и локализации всех desktop интерфейсов.

HTTPS не подтверждает качество голосовой связи или воспроизведения видео. Интервал Wilson описательный: коррелированные пробы не дают строгой гарантии покрытия. Реальные измерения и Authenticode не заявлены.

## Assets

NexRoute-0.9.0-win-x64.zip
NexRoute-0.9.0-win-x64.zip.sha256
NexRoute-0.9.0-validation.json
NexRoute-0.9.0-validation.md
