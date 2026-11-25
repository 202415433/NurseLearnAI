import type { LearningDictionary } from "@/lib/i18n-learning";
import type { EnrollmentStatus, LessonStatus } from "@/lib/learning";

// État d'une inscription ou d'une leçon : texte explicite et pictogramme décoratif (jamais la couleur seule).
const TONE: Record<EnrollmentStatus | LessonStatus, "success" | "warning" | "danger" | "neutral" | "info"> = {
  active: "info",
  completed: "success",
  pending: "warning",
  suspended: "warning",
  revoked: "danger",
  withdrawn: "neutral",
  not_started: "neutral",
  in_progress: "info",
};
const STYLE = {
  success: "border-success text-success",
  info: "border-primary text-primary",
  warning: "border-warning bg-warning-soft text-fg",
  danger: "border-danger bg-danger-soft text-danger",
  neutral: "border-border-strong text-fg-muted",
};
const ICON = { success: "✓", info: "•", warning: "⏸", danger: "⛔", neutral: "○" };

export function EnrollmentBadge({ status, t }: { status: EnrollmentStatus; t: LearningDictionary }) {
  const tone = TONE[status];
  return (
    <span
      data-testid="enrollment-status"
      data-status={status}
      className={`inline-flex items-center gap-1 rounded-full border px-3 py-1 text-sm font-medium ${STYLE[tone]}`}
    >
      <span aria-hidden="true">{ICON[tone]}</span>
      {t.status[status]}
    </span>
  );
}

export function LessonBadge({ status, t }: { status: LessonStatus; t: LearningDictionary }) {
  const tone = TONE[status];
  return (
    <span
      data-testid="lesson-status"
      data-status={status}
      className={`inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-xs font-medium ${STYLE[tone]}`}
    >
      <span aria-hidden="true">{ICON[tone]}</span>
      {t.lessonStatus[status]}
    </span>
  );
}
