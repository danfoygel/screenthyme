"""python3 Tools/BugPictures/reupload_test.py"""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from reupload import parse_range, picture_links, rewrite  # noqa: E402

REPO = "owner/bugs"
LINK = "https://github.com/owner/bugs/blob/main/reports/2026-01-01-abcd/1.jpg?raw=true"


class ReuploadTests(unittest.TestCase):
    def test_finds_committed_pictures(self):
        body = f"Text\n\n![Screenshot 1]({LINK})\n<img src=\"https://github.com/owner/bugs/blob/main/reports/x/2.png\">"
        self.assertEqual(picture_links(body, REPO), [(LINK, "reports/2026-01-01-abcd/1.jpg"),
                                                     ("https://github.com/owner/bugs/blob/main/reports/x/2.png",
                                                      "reports/x/2.png")])

    def test_leaves_other_links(self):
        body = ("https://api.github.com/repos/owner/bugs/contents/reports/x/1.jpg "
                "https://github.com/other/bugs/blob/main/reports/x/1.jpg?raw=true "
                "https://github.com/user-attachments/assets/123")
        self.assertEqual(picture_links(body, REPO), [])

    def test_rewrites_uploaded_links_only(self):
        body = f"![a]({LINK}) ![b](https://github.com/owner/bugs/blob/main/reports/y/1.jpg?raw=true)"
        new = rewrite(body, REPO, {"reports/2026-01-01-abcd/1.jpg": "https://github.com/user-attachments/assets/1"})
        self.assertEqual(new, "![a](https://github.com/user-attachments/assets/1) "
                              "![b](https://github.com/owner/bugs/blob/main/reports/y/1.jpg?raw=true)")
        self.assertEqual(len(picture_links(new, REPO)), 1)

    def test_range(self):
        self.assertEqual(parse_range("1-62"), (1, 62))
        self.assertEqual(parse_range("7"), (7, 7))


if __name__ == "__main__":
    unittest.main()
