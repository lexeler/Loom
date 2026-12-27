import unittest

from category_answers import explained


class CategoryAnswersTests(unittest.TestCase):
    def test_missing_group_is_not_an_age_difference(self):
        singles = ["=41.", ".", "=61."]
        self.assertFalse(explained("A a", [singles, singles], ["=41=61.", "=41."], set()))

    def test_new_character_can_join_two_groups(self):
        text = "A\U00011bc0a"
        middle = text[1].encode().hex()
        singles = [["=41.", ".", "=61."], ["=41.", f"={middle}.", "=61."]]
        whole = ["=41=61.", f"=41{middle}61."]
        self.assertEqual(explained(text, singles, whole, {ord(text[1])}), {ord(text[1])})
        self.assertFalse(explained(text, singles, whole, set()))
        self.assertFalse(explained(text, singles, [whole[0], f"=41{middle}."], {ord(text[1])}))


if __name__ == "__main__":
    unittest.main()
