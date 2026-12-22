"""Run with Python Playwright and its Chromium browser installed. No device or API keys needed."""
from pathlib import Path
import os
import unittest

from playwright.sync_api import sync_playwright


PAGE = (Path(__file__).resolve().parents[1] / 'app/src/main/assets/index.html').as_uri()


class NavigationLayout(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.playwright = sync_playwright().start()
        cls.browser = cls.playwright.chromium.launch(channel=os.getenv('PLAYWRIGHT_CHANNEL'))

    @classmethod
    def tearDownClass(cls):
        cls.browser.close()
        cls.playwright.stop()

    def test_editing_does_not_move_the_composer_or_steal_selection(self):
        page = self.browser.new_page(viewport={'width': 393, 'height': 854}, is_mobile=True)
        self.addCleanup(page.close)
        page.goto(PAGE)
        field = page.locator('#chatInput')
        field.focus()
        page.evaluate('permuseInsets(28, 0, 5, 0, 280, true, 1)')
        initial = field.bounding_box()
        field.fill('Red Blue Sky')
        field.evaluate('el => el.setSelectionRange(4, 8)')
        page.keyboard.insert_text('Green')
        self.assertEqual(field.input_value(), 'Red Green Sky')
        for text in ('word ' * 40, 'One\nTwo\nThree\nFour', 'Hi', ''):
            field.fill(text)
            self.assertEqual(field.bounding_box(), initial)
            self.assertTrue(field.evaluate('el => el === document.activeElement'))

    def test_photo_draft_waits_for_picker_and_goes_only_to_explicit_send(self):
        page = self.browser.new_page(viewport={'width': 393, 'height': 854}, is_mobile=True)
        self.addCleanup(page.close)
        page.add_init_script("""window.calls = [];
            window.Permuse = { invoke(raw) {
                const {id, op, args} = JSON.parse(raw);
                if (op === 'loadPrints') { queueMicrotask(() => window.permuseResult(id, true, [])); return; }
                window.calls.push({id, op, args});
                if (op === 'state') queueMicrotask(() => window.permuseResult(id, true,
                    {threads: [], base: 'https://fixture.invalid/v1', model: 'fixture'}));
            }}""")
        page.goto(PAGE)
        field = page.locator('#chatInput')
        field.fill('Describe')
        attach = page.get_by_role('button', name='Attach photo', exact=True)
        self.assertTrue(attach.is_visible())
        attach.click()
        self.assertTrue(page.locator('#chatSendBtn').is_disabled())
        field.fill('Describe this')
        field.press('Enter')
        self.assertEqual(page.evaluate('calls.map(c => c.op)'), ['state', 'pickPhoto'])
        page.evaluate("""() => {
            const canvas = document.createElement('canvas');
            const preview = canvas.toDataURL('image/jpeg');
            window.permuseResult(calls.at(-1).id, true, {id:'photo-1', preview});
        }""")
        self.assertTrue(page.get_by_role('button', name='Remove photo').is_visible())
        page.locator('#weatherQuickBtn').evaluate('button => button.click()')
        self.assertEqual(page.evaluate('calls.length'), 2)
        field.press('Enter')
        self.assertEqual(page.evaluate('calls.at(-1).args'),
                         {'text': 'Describe this', 'threadId': '', 'photoId': 'photo-1'})
        page.evaluate("window.permuseResult(calls.at(-1).id, false, 'Stopped by you.')")
        self.assertEqual(field.input_value(), 'Describe this')
        field.fill('')
        self.assertTrue(page.locator('#chatSendBtn').is_enabled())
        page.locator('#chatSendBtn').click()
        self.assertEqual(page.evaluate('calls.at(-1).args.photoId'), 'photo-1')
        self.assertEqual(page.evaluate('calls.at(-1).args.text'), '')
        page.evaluate("window.permuseResult(calls.at(-1).id, false, 'Stopped by you.')")
        page.get_by_role('button', name='Remove photo').click()
        self.assertTrue(page.locator('#chatSendBtn').is_disabled())
        self.assertEqual(page.evaluate('calls.at(-1).op'), 'removePhoto')
        field.fill('Wait for removal')
        field.press('Enter')
        self.assertEqual(page.evaluate('calls.at(-1).op'), 'removePhoto')
        self.assertTrue(page.locator('#attachPhoto').is_disabled())
        self.assertTrue(page.locator('#removePhoto').is_disabled())
        page.evaluate("permuseResult(calls.at(-1).id, false, 'Busy')")
        self.assertTrue(page.locator('#photoPreview').is_visible())
        self.assertEqual(field.input_value(), 'Wait for removal')
        page.locator('#removePhoto').click()
        self.assertEqual(page.evaluate('calls.at(-1).args.photoId'), 'photo-1')
        page.evaluate('permuseResult(calls.at(-1).id, true, true)')
        self.assertTrue(page.locator('#photoDraft').is_hidden())
        field.press('Enter')
        self.assertEqual(page.evaluate('calls.at(-1).args'), {'text': 'Wait for removal', 'threadId': ''})

    def test_oversized_bridge_message_preserves_draft_and_allows_retry(self):
        page = self.browser.new_page()
        self.addCleanup(page.close)
        page.add_init_script("""window.calls = [];
            window.Permuse = { invoke(raw) {
                const {id, op} = JSON.parse(raw);
                calls.push(op);
                if (op === 'loadPrints') queueMicrotask(() => permuseResult(id, true, []));
                if (op === 'state') queueMicrotask(() => permuseResult(id, true,
                    {threads: [], base: 'https://fixture.invalid/v1', model: 'fixture'}));
            }}""")
        page.goto(PAGE)
        field = page.locator('#chatInput')
        field.fill('"' * 81000)  # JSON escaping doubles the request length.
        field.press('Enter')
        self.assertEqual(page.evaluate('calls'), ['loadPrints', 'state'])
        self.assertEqual(len(field.input_value()), 81000)
        self.assertTrue(page.locator('#chatSendBtn').is_enabled())
        field.fill('Retry')
        field.press('Enter')
        self.assertEqual(page.evaluate('calls.at(-1)'), 'send')

    def test_photo_success_does_not_resend_photo_or_erase_next_draft(self):
        page = self.browser.new_page(viewport={'width': 393, 'height': 854}, is_mobile=True)
        self.addCleanup(page.close)
        page.add_init_script("""window.calls = []; window.saved = [];
            window.Permuse = {invoke(raw) {
                const {id, op, args} = JSON.parse(raw);
                if (op === 'loadPrints') { queueMicrotask(() => window.permuseResult(id, true, [])); return; }
                window.calls.push({id, op, args});
                if (op === 'state') queueMicrotask(() => window.permuseResult(id, true,
                    {threads: window.saved, base: 'https://fixture.invalid/v1', model: 'fixture'}));
                if (op === 'pickPhoto') queueMicrotask(() => window.permuseResult(id, true,
                    {id:'sample', preview:document.createElement('canvas').toDataURL('image/jpeg')}));
            }}""")
        page.goto(PAGE)
        field = page.locator('#chatInput')
        page.locator('#attachPhoto').click()
        field.fill('Please describe it')
        page.locator('#chatSendBtn').click()
        field.fill('My next question')
        page.evaluate("""() => {
            window.saved = [{id:'saved', messages:[{role:'assistant',content:'Fixture reply'}]}];
            window.permuseResult(calls.at(-1).id, true, {threadId:'saved'});
        }""")
        self.assertTrue(page.locator('#photoDraft').is_hidden())
        self.assertEqual(field.input_value(), 'My next question')
        field.press('Enter')
        self.assertEqual(page.evaluate('calls.at(-1).args'), {'threadId':'saved', 'text':'My next question'})

    def test_gallery_uses_native_print_and_waits_for_confirmed_clear(self):
        page = self.browser.new_page()
        self.addCleanup(page.close)
        page.add_init_script("""window.calls = [];
            window.Permuse = { invoke(raw) {
                const {id, op, args} = JSON.parse(raw);
                calls.push({id, op, args});
                if (op === 'loadPrints') queueMicrotask(() => permuseResult(id, true, []));
                if (op === 'state') queueMicrotask(() => permuseResult(id, true,
                    {threads: [], base: 'https://fixture.invalid/v1', imageModel: 'fixture'}));
                if (op === 'image') queueMicrotask(() => permuseResult(id, true,
                    {id:'native-id', prompt:args.prompt, model:'fixture', at:1234,
                     mime:'image/png'}));
            }}""")
        page.goto(PAGE)
        page.locator('[data-nav="images"]').click()
        page.locator('#imagePromptInput').fill('Test print')
        page.locator('#imageGenerateBtn').click()
        self.assertEqual(page.locator('#galleryTitle').inner_text(), 'Local prints (1)')
        self.assertEqual(page.evaluate('calls.map(c => c.op)'), ['loadPrints', 'state', 'image'])
        self.assertEqual(page.locator('#currentPrintImg').get_attribute('src'), '/prints/native-id')
        self.assertEqual(page.locator('#currentPrintDownload').get_attribute('href'), '/prints/native-id')
        page.locator('#currentPrintDownload').click()
        self.assertEqual(page.evaluate('calls.at(-1).op'), 'exportPrint')
        self.assertEqual(page.evaluate('calls.at(-1).args'), {'id': 'native-id'})
        page.evaluate('permuseResult(calls.at(-1).id, true, false)')  # Cancel the document picker.
        self.assertTrue(page.locator('#currentPrintCard').is_visible())
        clear = page.locator('#clearGalleryBtn')
        clear.click()
        self.assertEqual(page.evaluate('calls.at(-1).op'), 'clearPrints')
        self.assertTrue(clear.is_disabled())
        page.evaluate("permuseResult(calls.at(-1).id, false, 'Busy')")
        self.assertTrue(page.locator('#currentPrintCard').is_visible())
        clear.click()
        page.evaluate('permuseResult(calls.at(-1).id, true, true)')
        self.assertTrue(page.locator('#currentPrintCard').is_hidden())
        self.assertIsNone(page.locator('#currentPrintImg').get_attribute('src'))
        self.assertIsNone(page.locator('#currentPrintDownload').get_attribute('href'))

    def test_offline_tools_run_without_provider_and_never_send_input(self):
        page = self.browser.new_page(viewport={'width': 393, 'height': 854}, is_mobile=True)
        self.addCleanup(page.close)
        page.add_init_script("""window.calls = [];
            window.Permuse = { invoke(raw) {
                const {id, op} = JSON.parse(raw);
                if (op === 'loadPrints') { queueMicrotask(() => window.permuseResult(id, true, [])); return; }
                window.calls.push(op);
                if (op === 'state') queueMicrotask(() => window.permuseResult(id, true, {threads: []}));
            }}""")
        page.goto(PAGE)
        field = page.locator('#chatInput')
        for command, result in [('/calc 12 * 4', '48'), ('/convert 32 F to C', '0 °C'),
                                ('/checklist Wash\nDry', '- [ ] Wash\n- [ ] Dry'),
                                ('/dedupe Blue\nBlue\nYellow', 'Blue\nYellow'),
                                ('/count one two', '2 words'), ('/calc 12 / 0', 'zero'),
                                ('/calc 3 + bad', 'number'), ('/convert 2 m to kg', 'units')]:
            field.fill(command)
            field.press('Enter')
            output = page.locator('#offlineOutput')
            self.assertTrue(output.is_visible(), command)
            self.assertIn(result, output.inner_text())
            self.assertEqual(field.input_value(), command)
        field.fill('/calc 6 * 7')
        page.locator('#chatSendBtn').click()
        page.get_by_role('button', name='Use result').click()
        self.assertEqual(field.input_value(), '42')
        self.assertFalse(page.locator('#offlineOutput').is_visible())
        self.assertEqual(page.evaluate('calls'), ['state'])

    def test_reply_markdown_is_structured_without_executing_html(self):
        page = self.browser.new_page(viewport={'width': 393, 'height': 854}, is_mobile=True)
        self.addCleanup(page.close)
        reply = "**Bold** and `code`\n\n- one\n- two\n\n```\nx < y\n```\n<img src=x onerror=alert(1)>"
        page.add_init_script("""window.Permuse = {invoke(raw) {
            const {id, op} = JSON.parse(raw);
            if (op === 'loadPrints') { queueMicrotask(() => window.permuseResult(id, true, [])); return; }
            if (op === 'state') queueMicrotask(() => window.permuseResult(id, true,
                {threads: [{id:'t1', title:'T', at: 1, messages: [{role:'user', content:'Q'}, {role:'assistant', content: %s}]}]}));
        }}""" % __import__('json').dumps(reply))
        page.goto(PAGE)
        page.evaluate("document.querySelector('.thread-open-btn').click()")
        bubble = page.locator('.message.assistant .message-bubble').first
        self.assertTrue(bubble.locator('strong').is_visible())
        self.assertTrue(bubble.locator('code').first.is_visible())
        self.assertEqual(bubble.locator('ul li').count(), 2)
        self.assertTrue(bubble.locator('pre code').is_visible())
        self.assertEqual(page.locator('.message img').count(), 0)

    def test_vision_capability_blocks_photo_for_declared_text_only_model(self):
        page = self.browser.new_page(viewport={'width': 393, 'height': 854}, is_mobile=True)
        self.addCleanup(page.close)
        page.add_init_script("""window.calls = [];
            window.Permuse = { invoke(raw) {
                const {id, op} = JSON.parse(raw);
                if (op === 'loadPrints') { queueMicrotask(() => window.permuseResult(id, true, [])); return; }
                window.calls.push({id, op});
                if (op === 'state') queueMicrotask(() => window.permuseResult(id, true,
                    {threads: [], base: 'https://fixture.invalid/v1', model: 'text-only', modelCapabilities: {'text-only': false}}));
            }}""")
        page.goto(PAGE)
        page.locator('#attachPhoto').click()
        self.assertEqual(page.evaluate('calls.map(c => c.op)'), ['state'])
        self.assertIn('no image input', page.locator('#toastBanner').inner_text())
        self.assertTrue(page.locator('#view-providers').is_visible())

    def test_nav_and_composer_share_one_bottom_inset(self):
        for w, h, bottom, side in [(360, 640, 0, 0), (393, 852, 24, 0), (412, 915, 48, 0), (852, 393, 0, 44)]:
            with self.subTest(viewport=(w, h), system_bottom=bottom):
                page = self.browser.new_page(viewport={'width': w, 'height': h}, device_scale_factor=2, is_mobile=True, has_touch=True)
                try:
                    page.add_init_script('''window.Permuse = {invoke: raw => {
                        const {id, op} = JSON.parse(raw);
                        if (op === 'loadPrints') { queueMicrotask(() => window.permuseResult(id, true, [])); return; }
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
