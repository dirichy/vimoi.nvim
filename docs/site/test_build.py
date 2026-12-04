import html.parser
import unittest

from build import render_help


class HelpLinks(html.parser.HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.anchors = []
        self.links = []
        self.feed(text)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if "id" in attrs:
            self.anchors.append(attrs["id"])
        if tag == "a":
            self.links.append(attrs["href"])


class RenderHelpTest(unittest.TestCase):
    def test_moving_sections_preserves_links(self):
        source = "MERGE *vimoi-merge*\nSee |vimoi-merge|.\n"
        before = HelpLinks(render_help(source)[0])
        after = HelpLinks(render_help("New paragraph\n\n" + source)[0])
        self.assertEqual(before.anchors, after.anchors)
        self.assertEqual(before.links, after.links)

    def test_command_and_api_tags(self):
        rendered, tags = render_help("*:VimoiDiff* *vimoi.api.diff()*\n|vimoi.api.diff()|")
        parsed = HelpLinks(rendered)
        self.assertEqual(tags, {":VimoiDiff", "vimoi.api.diff()"})
        self.assertIn("#%3AVimoiDiff", parsed.links)
        self.assertIn("#vimoi.api.diff%28%29", parsed.links)

    def test_examples_are_literal_and_escaped(self):
        rendered, tags = render_help(
            'Example: >lua\n  print("*fake* |missing| <script>&")\n<\nReal *real*\n'
        )
        self.assertEqual(tags, {"real"})
        self.assertIn("*fake* |missing| &lt;script&gt;&amp;", rendered)
        self.assertNotIn("<script>", rendered)
        self.assertIn("</code>", rendered)

    def test_example_ends_before_unindented_text(self):
        rendered, tags = render_help('>lua\n  print("literal")\nHeading *real*\n')
        self.assertEqual(tags, {"real"})
        self.assertLess(rendered.index("</code>"), rendered.index('id="real"'))

    def test_external_reference_and_url(self):
        rendered, _ = render_help("|vim.ui.select()| https://example.com/?a=1&b=2")
        links = HelpLinks(rendered).links
        self.assertIn("https://neovim.io/doc/user/lua/#vim.ui.select()", links)
        self.assertIn("https://example.com/?a=1&b=2", links)

    def test_invalid_tags_fail_the_build(self):
        for source in ["*duplicate*\n*duplicate*", "|missing|"]:
            with self.subTest(source=source), self.assertRaises(ValueError):
                render_help(source)


if __name__ == "__main__":
    unittest.main()
