"""Offline WebView tests for the welcome view, model controls and loading feedback."""
import os
import unittest
from pathlib import Path

from playwright.sync_api import sync_playwright


PAGE = (Path(__file__).resolve().parents[1] / 'app/src/main/assets/index.html').as_uri()


class InterfaceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.playwright = sync_playwright().start()
        cls.browser = cls.playwright.chromium.launch(channel=os.getenv('PLAYWRIGHT_CHANNEL'))

    @classmethod
    def tearDownClass(cls):
        cls.browser.close()
        cls.playwright.stop()

    def open_page(self, width=393, height=852):
        page = self.browser.new_page(viewport={'width': width, 'height': height}, is_mobile=True,
                                     has_touch=True, device_scale_factor=2, offline=True)
        self.addCleanup(page.close)
        page.set_default_timeout(3500)
        page.add_init_script("""window.calls = [];
            window.Permuse = {invoke(raw) {
                const {id, op, args} = JSON.parse(raw);
                calls.push({id, op, args});
                if (op === 'loadPrints') queueMicrotask(() => permuseResult(id, true, []));
                if (op === 'state') queueMicrotask(() => permuseResult(id, true, {threads: []}));
            }}""")
        page.goto(PAGE)
        page.evaluate('permuseInsets(48, 0, 48, 0, 0, false, 2)')
        return page

    def test_welcome_and_drawer_adapt_to_motion_and_space(self):
        for width, height in [(320, 640), (393, 852), (852, 393)]:
            with self.subTest(viewport=(width, height)):
                page = self.open_page(width, height)
                self.assertTrue(page.locator('#chatScroll').evaluate(
                    'el => el.scrollHeight <= el.clientHeight + 1'))
                mark = page.locator('.welcome-mark svg')
                page.emulate_media(reduced_motion='no-preference')
                self.assertEqual(mark.evaluate('el => getComputedStyle(el).animationName'), 'turnMark')
                page.locator('#menuToggleBtn').click()
                self.assertEqual(mark.evaluate('el => getComputedStyle(el).animationPlayState'), 'paused')
                self.assertTrue(page.locator('#mainStage').evaluate('el => el.inert'))
                self.assertTrue(page.locator('.drawer-footer .segment-btn').evaluate_all(
                    'buttons => buttons.every(b => b.scrollWidth <= b.clientWidth && b.clientHeight >= 44)'))
                page.keyboard.press('Escape')
                self.assertEqual(page.evaluate('document.activeElement.id'), 'menuToggleBtn')
                page.emulate_media(reduced_motion='reduce')
                self.assertEqual(mark.evaluate('el => getComputedStyle(el).animationName'), 'none')
                for tab in ('images', 'explore', 'library', 'providers'):
                    page.locator(f'[data-nav={tab}]').click()
                    self.assertTrue(page.locator(f'#view-{tab} .page-scroll').evaluate(
                        'el => el.scrollWidth <= el.clientWidth + 1'))

    def test_offline_tiles_leave_drafts_and_requests_under_user_control(self):
        page = self.open_page()
        field = page.locator('#chatInput')
        for i, result in enumerate(['42', '0 °C', '2 words', '- [ ] Milk', 'Blue\nYellow']):
            page.locator('#openOfflineBtn').click()
            page.locator('#offlineTools button').nth(i).click()
            self.assertTrue(page.locator('#offlineResult').is_hidden())
            page.get_by_role('button', name='Run offline').click()
            self.assertIn(result, page.locator('#offlineOutput').inner_text())
            field.fill('')
        field.fill('Unsent text')
        page.locator('[data-nav=explore]').click()
        page.locator('#offlineTools button').first.click()
        self.assertEqual(field.input_value(), 'Unsent text')
        self.assertEqual(page.evaluate('calls.map(c => c.op)'), ['loadPrints', 'state'])

    def test_provider_and_image_disclosure_and_real_loading_states(self):
        page = self.open_page()
        page.locator('[data-nav=images]').click()
        page.locator('#imagePromptInput').fill('Test drawing')
        page.locator('#imageGenerateBtn').click()
        page.locator('#providerBaseInput').fill('https://fixture.invalid/v1')
        page.locator('#providerOptions summary').click()
        timeout = page.locator('#providerTimeoutInput')
        timeout.fill('8')
        page.locator('#providerOptions summary').click()
        page.locator('#providerSaveBtn').click()
        self.assertTrue(timeout.is_visible())
        self.assertEqual(page.evaluate('document.activeElement.id'), 'providerTimeoutInput')
        timeout.fill('65')
        page.locator('#providerSaveBtn').click()
        self.assertEqual(page.evaluate('calls.at(-1).args.readTimeout'), 65)
        page.evaluate("permuseResult(calls.at(-1).id, true, calls.at(-1).args)")
        page.locator('#providerFetchModelsBtn').click()
        loader = page.locator('#providerForm .model-loading')
        self.assertTrue(loader.is_visible())
        page.evaluate("permuseResult(calls.at(-1).id, false, 'Offline')")
        self.assertTrue(loader.is_hidden())
        self.assertTrue(page.locator('#providerFetchModelsBtn').is_enabled())
        page.locator('#providerFetchModelsBtn').click()
        page.evaluate("permuseResult(calls.at(-1).id, true, ['example-model'])")
        self.assertTrue(page.locator('#providerModelsChips').is_visible())
        page.locator('[data-nav=images]').click()
        page.locator('#imageForm summary').click()
        page.locator('#imageModelInput').fill('custom-image')
        page.locator('#imageForm summary').click()
        self.assertEqual(page.locator('#imageModelSummary').inner_text(), 'custom-image')
        page.locator('#imageGenerateBtn').click()
        self.assertEqual(page.evaluate('calls.at(-1).args'), {'prompt': 'Test drawing', 'model': 'custom-image'})
        self.assertTrue(page.locator('#printPending').is_visible())
        page.evaluate("permuseResult(calls.at(-1).id, false, 'Stopped')")
        self.assertTrue(page.locator('#printPending').is_hidden())
        self.assertEqual(page.locator('#imagePromptInput').input_value(), 'Test drawing')


if __name__ == '__main__':
    unittest.main()
