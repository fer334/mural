import unittest

from scripts.compare_review_schedulers import Review, SCENARIOS, SM2, replay


class ReviewSchedulerComparisonTests(unittest.TestCase):
    def test_steady_recall(self):
        rows = replay(SCENARIOS["Steady recall across contexts"])
        self.assertEqual([(mural, sm2) for _, mural, sm2 in rows],
                         [(1, 1), (5, 7), (21, 22), (36, 60)])

    def test_lapse_does_not_move_mural_due_but_restarts_sm2(self):
        self.assertEqual(replay(SCENARIOS["Later lapse"])[-1][1:], (21, 10))

    def test_same_day_does_not_add_a_mural_recall_day(self):
        self.assertEqual(replay(SCENARIOS["Repeated on one day"])[1][1:], (1, 6))

    def test_ungraded_assistance_cannot_be_a_sm2_review(self):
        self.assertEqual(replay(SCENARIOS["Only shown or assisted"])[-1][1:], (2, None))

    def test_ease_is_bounded_when_failures_reset_repetitions(self):
        state = SM2()
        for day in range(5):
            state.apply(Review(day, "café", "lapse", 0))
        self.assertEqual((state.ease, state.repetitions, state.due), (130, 0, 5))
        state.apply(Review(5, "café", "independent", 4))
        self.assertEqual((state.ease, state.repetitions, state.due), (130, 1, 6))

    def test_invalid_grade_is_rejected(self):
        with self.assertRaises(ValueError):
            SM2().apply(Review(0, "café", "independent", 6))
