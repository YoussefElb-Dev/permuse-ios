// Fast wiring and privacy checks for non-Apple hosts; run ReadingTests on an iOS simulator too.
import {readFileSync, existsSync} from 'node:fs';
import {test} from 'node:test';
import assert from 'node:assert/strict';

function source(name) {
    const url = new URL(`../Permuse/${name}.swift`, import.meta.url);
    return existsSync(url) ? readFileSync(url, 'utf8') : '';
}
const chat = source('ChatView'), answer = source('AnswerView');
function includes(text, ...tokens) {
    for (const token of tokens) assert.ok(text.includes(token), `Missing ${token}`);
}

test('Ask Aside requires an explicit selection, an isolated route and explicit send', () => {
    includes(chat, 'Ask Aside', '.aside(entry.id)', 'readingSheet == nil');
    const aside = source('ReadingAside');
    includes(aside, 'textView.selectedRange', 'Range(range, in: text)', 'isEditable = false',
        'studio.temporary()', 'session.useModel', 'session.includeInstructions = false',
        'session.ephemeral', 'session.send()', 'session.stop()', 'sourceID', 'studio.locked');
    const mini = aside.slice(aside.indexOf('struct AsideChat: View'));
    assert.doesNotMatch(mini, /studio\.|entry\.|UIPasteboard|UserDefaults|@AppStorage|URLSession/);
    includes(mini, 'let selection: String', 'session.thread == nil', 'Button("Send"');
});

test('Timeline reveals real message IDs and resolves milestones only against visible data', () => {
    includes(chat, 'Conversation timeline', 'ReadingTimeline(', 'jumpTo =', 'collapsed.remove(id)', 'proxy.scrollTo(id');
    includes(source('ReadingTimeline'), 'studio.visibleThreads', 'studio.bench.clips', 'milestonesOnly',
        'jump(item.id)', 'Bookmark', 'Branch', 'Attachment', 'Milestone');
});

test('Private model stats do not store message text or model names', () => {
    const marks = source('ReadingMarks');
    includes(marks, 'studio.visibleThreads', 'entry.model ?? thread.route.model', 'studio.ephemeral', 'studio.locked',
        'thread.id', 'entry.id', 'Clear', 'Helpful', 'Not helpful');
    const persisted = marks.slice(marks.indexOf('struct ReadingMarks:'), marks.indexOf('struct ModelRatings'));
    assert.doesNotMatch(persisted, /var (text|model|title|prompt|provider):/);
    assert.doesNotMatch(marks, /\.send\(|URLSession|UIPasteboard|\.updateBench/);
    includes(chat, 'ReadingRatingMenu(', 'ModelRatings(');
});

test('Follow-ups stage editable drafts; messages and code are independently collapsible', () => {
    includes(chat, 'ReadingFollowUp', 'collapsed.insert(entry.id)', 'Expand message', 'Collapse message');
    const follow = source('ChatActionViews').split('enum ReadingFollowUp')[1] ?? '';
    includes(follow, 'studio.draft =', 'studio.thread?.messages.last?.id', 'studio.locked', 'studio.draft.isEmpty');
    assert.doesNotMatch(follow, /studio\.send\(/);
    includes(answer, 'Collapse code', 'Expand code', 'if !collapsed');
});

test('Reading preferences are applied to the transcript and respect system accessibility', () => {
    const opts = source('ReadingOptions');
    includes(opts, 'struct ReadingOptions: View', 'traditional', 'bubble', 'minimal', 'compact', 'comfortable',
        'ColorPicker', 'fontDesign', 'lineSpacing', 'messageSpacing', 'avatars', 'streamingEffects',
        'colorSchemeContrast', '@AppStorage');
    includes(chat, 'style.messageSpacing', 'style.avatars', 'style.streamingEffects', 'motion.reduced',
        'ReadingBackground(', 'style.layout == .bubble', 'style.layout == .minimal');
    includes(answer, 'style.lineSpacing', 'style.fontDesign');
});

test('Reply image uses formatted, inert content and a bounded, explicit share preview', () => {
    includes(chat, 'Share reply as image', 'ReadingImagePreview(text: entry.text)');
    includes(answer, 'if imageMode', 'rich[range].link = nil');
    const image = source('ReadingImage');
    includes(image, 'ImageRenderer', 'AnswerContent(', 'imageMode: true', 'ShareLink(', 'height <=', 'utf8.count');
    assert.doesNotMatch(image, /UIPasteboard|FileManager|UserDefaults|URLSession|\.thread|\.draft/);
});

test('Generated transcript initializer keeps required arguments in declaration order', () => {
    const fields = chat.split('private struct ChatTranscript: View {')[1].split('var body:')[0];
    const args = chat.split('ChatTranscript(thread:')[1].split('.environment(')[0];
    const names = [...fields.matchAll(/^    (?:let |@(?:Binding|ObservedObject) var )(\w+):/gm)].map(m => m[1]);
    const positions = names.slice(1).map(name => args.indexOf(name + ':'));
    assert.ok(positions.every((n,i) => n >= 0 && (!i || n > positions[i-1])), names.join(', '));
});
