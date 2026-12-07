# Strategy Lab ranking model

NexRoute 0.7.1 сохраняет explainable ranking, но использует повторные **HTTPS-наблюдения** для доступности. DNS, TLS, ICMP, HLS, streaming и DPI-range помечены как diagnosticOnly и не повышают score, если HTTPS не работает.

NexRoute 0.6.4 replaced the legacy one-shot synthetic score with an explainable repeated-observation ranking model.

## Measurement contract

Each selected strategy is tested for three rounds. The current Strategy Lab probe records HTTPS endpoint outcomes for built-in targets plus enabled Service Matrix targets. GitHub is treated as a control target. Optional HTTP latency, packet-loss, jitter and throughput values are recorded only when the underlying probe returns them.

A missing measurement is `null` / unavailable. It is never converted to zero.

## Eligibility before scoring

A strategy is ranked only when all of the following are true:

- the strategy started;
- at least six measured non-control observations exist;
- at least one critical-service target exists;
- each measured critical target has at least two observations;
- a control target exists with at least two observations;
- every measured control observation passed.

If any condition is not satisfied, `rankingState` is `inconclusive`, `score` is null and `inconclusiveReason` explains why. Inconclusive candidates are never placed ahead of eligible candidates.

A control failure is intentionally not scored as a strategy failure because it can indicate a general connectivity problem that prevents Strategy Lab from attributing the failure to the tested strategy.

## Score

For eligible candidates the normalized score uses these weights:

| Component | Weight |
| --- | ---: |
| Critical-service availability | 60% |
| Secondary-target availability | 10% |
| Repeated-observation stability | 20% |
| Optional telemetry | 10% |

Optional telemetry is itself the average of the available normalized latency, packet-loss, jitter and throughput components. Missing telemetry components are excluded and the available score weights are renormalized. This prevents an unsupported or missing throughput/latency probe from becoming a synthetic zero.

Controls are a gate and do not add score.

## Stability

For every non-control target with at least two measurements, Strategy Lab calculates consistency from its repeated pass/fail history. Always-pass and always-fail target histories are stable; alternating or partial 1-of-3 / 2-of-3 histories receive a lower stability value. Availability still distinguishes a consistently failing target from a consistently passing one.

This separation makes the ranking prefer a consistently good strategy over a similarly available but flapping strategy without hiding actual pass rate.

## Explainability

Each history result stores:

- critical, secondary, control and overall availability percentages;
- stability and optional telemetry scores;
- observation and control-observation counts;
- pass/measurement counts and pass rate for every measured endpoint;
- pass/measurement counts and pass rate by protocol;
- latency/loss/jitter/throughput values when measured;
- explicit readiness booleans for YouTube, Discord and Telegram;
- `inconclusiveReason` or `recommendationReason`.

The winning explanation includes the critical endpoint and control `passed/measured` evidence and, when a runner-up exists, the critical-availability, stability and normalized-score deltas.

## Deterministic tie-break

Eligible candidates are ordered by:

1. normalized score descending;
2. critical-service availability descending;
3. stability descending;
4. strategy file id/name ascending.

The final strategy-id rule makes exact ties deterministic and is called out in the winner explanation.

## History compatibility

New runs use history schema 4 and ranking schema 1. The 0.7.1 measurement model is https-primary-071; previous history files are not modified. The CLI and native Dashboard understand the new fields, including `inconclusive` and winner explanations. Older history files remain readable through the legacy score display path; NexRoute does not rewrite old history into the new model.

## 0.9.0: контролируемое расписание и неопределённость

Активный classic Lab фиксирует цели перед тестом, выполняет пять раундов и циклически сдвигает порядок целей между раундами. Для eligibility обязательны ровно одно измеренное HTTPS-наблюдение на каждую цель/раунд и здоровые controls; DNS, TLS, ICMP, HLS, DPI range и throughput не подменяют HTTPS. В JSON сохраняются Wilson 95% на цель и суммарный critical, медиана/min/max успешных HTTPS-задержек. Интервалы описательные: зависимость наблюдений, сетевые изменения и разные цели не гарантируют статистическую независимость, интервалы не определяют score. Сравнение HTTPS не подтверждает voice/streaming. Локальный HMAC проверяется до и после теста; изменение или неизвестный контекст запрещает рекомендацию. При просмотре истории отображается предупреждение о stale evidence.

Планы workers сохраняют timestamp и HMAC evidence; перед автоматическим переключением production winws host заново проверяет этот контекст. Старые планы без признака freshness не разрешают автоматический fallback; явный старт выбранной стратегии остаётся доступен.


## 0.9.1 — Runtime restoration

Lab refuses active, failed or unverified workers, foreign services, transitional or untracked runtime. Before stopping, the current worker and legacy configuration is rechecked under the runtime operation lock. The previous legacy service command is preserved; only a previously running service is restarted. A restoration failure is saved as `restorationStatus=restore-failed`, invalidates context and disables recommendations. An interrupted/power-loss run still needs a durable recovery journal; no such guarantee is claimed.
