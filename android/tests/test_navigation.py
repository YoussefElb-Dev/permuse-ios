"""Run with Python Playwright and its Chromium browser installed. No device or API keys needed."""
from pathlib import Path
import unittest

from playwright.sync_api import sync_playwright


PAGE = (Path(__file__).resolve().parents[1] / 'app/src/main/assets/index.html').as_uri()


class NavigationLayout(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.playwright = sync_playwright().start()
        cls.browser = cls.playwright.chromium.launch()

    @classmethod
    def tearDownClass(cls):
        cls.browser.close()
        cls.playwright.stop()

    def test_nav_and_composer_share_one_bottom_inset(self):
        for w, h, bottom, side in [(360, 640, 0, 0), (393, 852, 24, 0), (412, 915, 48, 0), (852, 393, 0, 44)]:
            with self.subTest(viewport=(w, h), system_bottom=bottom):
                page = self.browser.new_page(viewport={'width': w, 'height': h}, device_scale_factor=2, is_mobile=True, has_touch=True)
                try:
                    page.add_init_script('''window.Permuse = {invoke: raw => {
                        const {id, op} = JSON.parse(raw);
                        if (op !== 'state') throw new Error('Unexpected request: ' + op);
                        queueMicrotask(() => window.permuseResult(id, true, {threads: []}));
                    }}''')
                    page.goto(PAGE)
                    def insets(ime=0, visible=False):
                        # The native host reports physical pixels, including when a legacy OS resizes the view.
                        page.evaluate('args => window.permuseInsets(...args)', [48, side*2, bottom*2, side*2, ime*2, visible, 2])

                    def bottom_of(rect):
                        return rect['y'] + rect['height']

                    insets()
                    pill = page.locator('.floating-pill-nav')
                    form = page.locator('#chatComposerForm')
                    rect = pill.bounding_box()
                    self.assertAlmostEqual(h - bottom_of(rect), max(4, bottom), delta=1)
                    self.assertGreaterEqual(rect['x'], side)
                    self.assertLessEqual(rect['x'] + rect['width'], w - side)
                    self.assertAlmostEqual(rect['y'] - bottom_of(form.bounding_box()), 6, delta=1)
                    for name in ('images', 'explore', 'library', 'providers', 'chat'):
                        tab = page.locator(f'[data-nav="{name}"]')
                        self.assertGreaterEqual(tab.bounding_box()['height'], 48)
                        tab.tap()
                        self.assertTrue(page.locator('#view-' + name).is_visible())
                        self.assertAlmostEqual(bottom_of(pill.bounding_box()), bottom_of(rect), delta=1)
                    page.locator('#chatInput').fill('Keep this draft')
                    for ime in (240, 0):  # overlay keyboard, then an already-resized WebView
                        insets(ime, True)
                        self.assertTrue(pill.is_hidden())
                        self.assertAlmostEqual(h - bottom_of(form.bounding_box()), ime + 10, delta=1)
                    insets()
                    self.assertEqual(page.locator('#chatInput').input_value(), 'Keep this draft')
                    self.assertAlmostEqual(bottom_of(pill.bounding_box()), bottom_of(rect), delta=1)
                finally:
                    page.close()


if __name__ == '__main__':
    unittest.main()
