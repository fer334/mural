# Mural conversation recall vs. SM-2

**Decision: keep the existing scheduler.** A synthetic replay shows how the due
dates differ, not whether either algorithm improves retention. This experiment
does not change the app, its saved data, or the IPA.

Run from the repository root:

```sh
python3 scripts/compare_review_schedulers.py
python3 -m unittest scripts.tests.test_compare_review_schedulers
```

The benchmark plays the same fabricated, whole-day event history through both
policies. It does not simulate what would happen if reviews followed the
proposed schedules.

- Mural projects due dates from validated conversation evidence in
  [LearningEngine.swift](../apps/ios/Core/LearningEngine.swift). A date is
  anchored to the last independent recall (otherwise last observation). It uses
  1, 4 or 14 days according to how many distinct days/contexts support the
  recall; a later lapse reduces the displayed bars but does not move the date.
  The [current flashcard deck](../apps/ios/Core/FlashcardDeck.swift) is read-only.
- The comparison uses the interval and easiness rules from
  [Piotr Woźniak’s SM-2 description](https://super-memory.org/archive/english/ol/sm2.htm)
  ([mirror of the original text](https://github.com/clockzhong/OpenSuperMemo/blob/master/SM2/Docs/SuperMemo%202_%20Algorithm.html)).
  It applies the new grade to ease, resets the interval sequence on failure, and
  rounds up fractional intervals. It does not generate the original method’s
  same-day retries below grade four. Grades are supplied in the fixtures, never
  inferred from a transcript, assisted recall, or exposure.

Example next due dates, with all dates relative to the first observation:

| Synthetic trace | Mural | SM-2 |
| --- | ---: | ---: |
| Four independent recalls across contexts through day 22 | 36 | 60 |
| Lapse on day 9 after three independent recalls | 21 | 10 |
| Second graded success on the same day | 1 | 6 |
| Assisted evidence only, last observed on day 1 | 2 | Not scheduled |

The earlier retry after a lapse is interesting; the much later due date after
repeated successes is not demonstrably better. A defensible next step is a
separate, opt-in flashcard pilot, not replacing conversation recall. Give
learners an explicit self-grading action, keep the pilot's history local and
separate, and retain the old views and backups. Compare unaided correctness
after fixed delays at equal daily review budgets; also measure reviews per
retained card, completion, and overdue burden. Without that evidence, do not
migrate historic conversation evidence into SM-2 grades.
