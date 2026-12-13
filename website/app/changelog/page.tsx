import { ExternalLink, GitCommitHorizontal } from "lucide-react";
import { getStableReleases } from "@/lib/github";
import { createMetadata } from "@/lib/metadata";
import { excerptMarkdown, formatDate } from "@/lib/utils";
import { PageHero, StatusBadge } from "@/components/ui/primitives";

export const revalidate = 900;
export const metadata = createMetadata(
  "Changelog NexRoute",
  "История стабильных релизов NexRoute на основе GitHub Releases.",
  "/changelog",
);

const fallback = [
  {
    version: "0.9.3",
    date: "2026-12-13",
    summary: "Проверка содержимого обновлений, восстановление после прерванной установки и тест миграции Windows.",
  },
  {
    version: "0.9.2",
    date: "2026-12-13",
    summary: "Восстановление DNS при сбоях, проверка задач автозапуска и раздельный отчёт об откате.",
  },
  {
    version: "0.9.1",
    date: "2026-12-07",
    summary: "Performance & Stability: ускоренная JSONL-ротация, общий статус desktop, безопасный отказ Strategy Lab и измерения runtime.",
  },
  {
    version: "0.9.0",
    date: "2026-12-06",
    summary: "Quality & Observability: повторяемые HTTPS-измерения, ограниченная история, состав ZIP и актуальные metadata.",
  },
  {
    version: "0.8.0",
    date: "2026-12-06",
    summary: "Runtime Architecture: bounded failover, восстановление после ошибки запуска, revision guard, изоляция состояния и проверка актуальности рекомендаций.",
  },
  {
    version: "0.7.4",
    date: "2026-12-06",
    summary: "Critical Safety Hotfix: обязательная аттестация обновлений, изоляция backup, журнал восстановления, проверка DNS process identity и cooldown.",
  },
  {
    version: "0.7.3",
    date: "2026-11-29",
    summary: "Изоляция управления процессами, отдельные ошибки отката и запуска, обновление конфигурации supervisor и воспроизводимая сборка сайта.",
  },
  {
    version: "0.7.2",
    date: "2026-11-10",
    summary: "Service Matrix: безопасное управление PID, защита от второго supervisor, cooldown, диагностика пересечений фильтров и адресное управление workers.",
  },
  {
    version: "0.7.1",
    date: "2026-11-10",
    summary: "Strategy Lab: HTTPS-рейтинг, проверка TLS, диагностика DNS A/AAAA, безопасный ZIP и объяснимые результаты.",
  },
  {
    version: "0.7.0",
    date: "2026-11-10",
    summary: "Strategy Manifest: декларативные 21 профиль, проверяемый генератор, golden regression и SHA-256 provenance.",
  },
  {
    version: "0.6.6",
    date: "2026-11-10",
    summary: "Стабилизация документации, release metadata и updater regression.",
  },
  {
    version: "0.6.5",
    date: "2026-09-21",
    summary: "Возвращено числовое меню, переработан Strategy Lab с повторными проверками и live-прогрессом.",
  },
  {
    version: "0.6.4",
    date: "2026-09-20",
    summary: "Flowseal 1.10.3, 22 upstream-стратегии, 24 patch targets и hardening.",
  },
  {
    version: "0.6.1",
    date: "2026-08-04",
    summary:
      "Hot Bug Fix: исправлен запуск service.bat, nexroute.bat и nexroute-update.cmd из Windows-папок с пробелами и кириллицей; добавлен реальный launcher gate.",
  },
  {
    version: "0.6.0",
    date: "2026-08-03",
    summary:
      "Изолированные workers, deterministic failover, native tray/dashboard/viewer, four-subject attestations, signed validation reports и transactional updates.",
  },
  {
    version: "0.5.0",
    date: "2026-08-02",
    summary:
      "Arrow-key Control Node, Strategy Lab scoring, Service Matrix automation, monitoring, tray, DNS modes, backup и diagnostics.",
  },
  {
    version: "0.4.1",
    date: "2026-08-02",
    summary:
      "Windows PowerShell 5.1 compatibility для Strategy Lab, UTF-8 BOM и одинаковая online/offline package verification.",
  },
  {
    version: "0.4.0",
    date: "2026-08-02",
    summary:
      "Production-ready Next.js website, documentation routes, GitHub Release integration и dedicated website CI.",
  },
];

export default async function ChangelogPage() {
  const releases = await getStableReleases(12);
  return (
    <>
      <PageHero
        eyebrow="CHANGELOG"
        title="История версий"
        description="Стабильные релизы загружаются из GitHub. При недоступности API используется фактическая история из CHANGELOG.md."
      />
      <div className="mx-auto max-w-5xl px-4 py-20 sm:px-6 sm:py-28 lg:px-8">
        <div className="relative space-y-6 before:absolute before:bottom-0 before:left-[19px] before:top-0 before:w-px before:bg-white/8">
          {(releases.length ? releases : fallback).map((release) => {
            const isApi = "tagName" in release;
            const version = release.version;
            const date = isApi ? release.publishedAt : release.date;
            const summary = isApi ? excerptMarkdown(release.body, 360) : release.summary;
            const href = isApi ? release.htmlUrl : `https://github.com/Onmaynec/NexRoute/releases/tag/v${version}`;
            return (
              <article key={version} className="relative pl-14">
                <div className="absolute left-0 top-6 flex size-10 items-center justify-center rounded-full border border-cyan-300/16 bg-[#071015] text-cyan-200">
                  <GitCommitHorizontal className="size-4" />
                </div>
                <div className="rounded-3xl border border-white/8 bg-white/[0.02] p-6 sm:p-7">
                  <div className="flex flex-wrap items-center justify-between gap-3">
                    <div className="flex items-center gap-3">
                      <h2 className="text-2xl font-semibold text-white">v{version}</h2>
                      <StatusBadge status="success">stable</StatusBadge>
                    </div>
                    <time className="text-xs text-zinc-600">{formatDate(date)}</time>
                  </div>
                  <p className="mt-4 text-sm leading-7 text-zinc-400">{summary || "Описание изменений доступно в GitHub Release."}</p>
                  <a href={href} target="_blank" rel="noreferrer" className="mt-5 inline-flex items-center gap-2 text-sm text-cyan-200 hover:text-cyan-100">
                    GitHub Release <ExternalLink className="size-3.5" />
                  </a>
                </div>
              </article>
            );
          })}
        </div>
      </div>
    </>
  );
}
