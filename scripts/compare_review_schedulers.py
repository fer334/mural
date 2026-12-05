#!/usr/bin/env python3
"""Offline due-date replay on invented traces; not a retention experiment."""

from dataclasses import dataclass


@dataclass(frozen=True)
class Review:
    day: int
    context: str
    kind: str
    quality: int | None


def mural_due(history: list[Review]) -> int:
    """Day-level projection of LearningEngine.project (UTC, whole-day fixtures)."""
    independent = [review for review in history if review.kind == "independent"]
    days = {event.day for event in independent}
    contexts = {event.context for event in independent}
    interval = 1
    if len(days) >= 2:
        interval = 4
    if len(days) >= 3 and len(contexts) >= 2 and independent[-1].day - independent[0].day >= 7:
        interval = 14
    return (independent or history)[-1].day + interval


@dataclass
class SM2:
    ease: int = 250  # Store hundredths to make round-up exact.
    repetitions: int = 0
    interval: int = 0
    due: int | None = None

    def apply(self, review: Review) -> None:
        quality = review.quality
        if quality is None:
            return
        if not 0 <= quality <= 5:
            raise ValueError("SM-2 quality must be 0–5")
        # Grade affects ease; a failure resets the interval sequence, not ease to 2.50.
        miss = 5 - quality
        self.ease = max(130, self.ease + 10 - miss * (8 + 2 * miss))
        if quality < 3:
            self.repetitions, self.interval = 0, 1
        else:
            self.repetitions += 1
            if self.repetitions == 1:
                self.interval = 1
            elif self.repetitions == 2:
                self.interval = 6
            else:
                self.interval = (self.interval * self.ease + 99) // 100
        self.due = review.day + self.interval


SCENARIOS = {
    "Steady recall across contexts": [
        Review(0, "café", "independent", 4),
        Review(1, "travel", "independent", 4),
        Review(7, "friends", "independent", 4),
        Review(22, "travel", "independent", 4),
    ],
    "Later lapse": [
        Review(0, "café", "independent", 4),
        Review(1, "travel", "independent", 4),
        Review(7, "friends", "independent", 4),
        Review(9, "travel", "lapse", 2),
    ],
    "Repeated on one day": [
        Review(0, "café", "independent", 4),
        Review(0, "café", "independent", 4),
        Review(1, "café", "independent", 4),
    ],
    "Only shown or assisted": [
        Review(0, "café", "exposure", None),
        Review(1, "friends", "assisted", None),
    ],
}


def replay(history: list[Review]) -> list[tuple[Review, int, int | None]]:
    state = SM2()
    timeline = []
    for index, review in enumerate(history, start=1):
        state.apply(review)
        timeline.append((review, mural_due(history[:index]), state.due))
    return timeline


def main() -> None:
    print("| Synthetic situation | Day | Mural evidence | SM-2 grade | Mural due | SM-2 due |")
    print("|---|---:|---|---:|---:|---:|")
    for label, reviews in SCENARIOS.items():
        for review, mural, sm2 in replay(reviews):
            grade = review.quality if review.quality is not None else "—"
            due = sm2 if sm2 is not None else "—"
            print(f"| {label} | {review.day} | {review.kind} | {grade} | {mural} | {due} |")


if __name__ == "__main__":
    main()
