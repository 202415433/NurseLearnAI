"use client";

// Suivi de consultation : signale l'ouverture de la leçon puis la position de lecture atteinte (bloc le
// plus avancé, au plus une fois toutes les 4 s). Le serveur calcule seul la progression ; un refus
// (inscription suspendue, révoquée, édition retirée) recharge la page, qui affiche alors le motif.
import { useRouter } from "next/navigation";
import { useEffect, useRef } from "react";

import { clientEventId } from "@/lib/client-id";
import { recordProgressAction } from "@/lib/learning-actions";

const STOP = new Set([
  "enrollment_pending",
  "enrollment_suspended",
  "enrollment_revoked",
  "enrollment_withdrawn",
  "retracted",
  "membership",
  "role",
  "not_found",
  "forbidden",
]);

export function LessonTracker({
  enrollment,
  lessonVersion,
  readOnly,
  resumeBlock,
}: {
  enrollment: string;
  lessonVersion: string;
  readOnly: boolean;
  resumeBlock: string | null;
}) {
  const router = useRouter();
  const furthest = useRef(-1);
  const sent = useRef(-1);
  const stopped = useRef(false);

  useEffect(() => {
    if (resumeBlock) document.getElementById(`bloc-${resumeBlock}`)?.scrollIntoView({ block: "start" });
  }, [resumeBlock]);

  useEffect(() => {
    if (readOnly) return;
    const handle = (r: { ok: boolean; code?: string }) => {
      if (!r.ok && r.code && STOP.has(r.code)) {
        stopped.current = true;
        router.refresh();
      }
    };
    void recordProgressAction({ enrollment, lessonVersion, action: "open", clientEvent: clientEventId() }).then(handle);
    const blocks = Array.from(document.querySelectorAll<HTMLElement>("[data-block-id]"));
    const observer = new IntersectionObserver(
      (entries) => {
        for (const e of entries) {
          if (!e.isIntersecting) continue;
          const index = blocks.indexOf(e.target as HTMLElement);
          if (index > furthest.current) furthest.current = index;
        }
      },
      { threshold: 0.6 },
    );
    blocks.forEach((b) => observer.observe(b));
    const timer = window.setInterval(() => {
      if (stopped.current || furthest.current <= sent.current) return;
      sent.current = furthest.current;
      const block = blocks[furthest.current]?.dataset.blockId;
      if (!block) return;
      void recordProgressAction({
        enrollment,
        lessonVersion,
        action: "position",
        block,
        clientEvent: clientEventId(),
      }).then(handle);
    }, 4000);
    return () => {
      observer.disconnect();
      window.clearInterval(timer);
    };
  }, [enrollment, lessonVersion, readOnly, router]);

  return null;
}
