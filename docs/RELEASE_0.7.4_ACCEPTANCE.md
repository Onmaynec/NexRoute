# NexRoute 0.7.4 — критерии готовности релиза

## Автоматизированные проверки

- [ ] Pester: negative trust cases, existing migration/rollback, process ownership and DNS snapshots.
- [ ] Required files, upstream and patch report validated for both build modes.
- [ ] Four release assets published and attested.
- [ ] Website typecheck/build; version, notes and documentation synchronized.

## Ручные проверки (не подменяются CI)

- [ ] Windows 10/11: переход с 0.7.3 в отдельную установку после ручной проверки.
- [ ] Две установки в одном каталоге: независимые backup and rollback, повреждённый manifest rejected.
- [ ] Принудительное завершение updater в процессе копирования; восстановление из pending-update.json.
- [ ] Реальный DoT: PID reuse, DHCP/static IPv4/IPv6, сбой переключения и восстановление DNS.
- [ ] No changes to unrelated Windows services, tasks or processes.
