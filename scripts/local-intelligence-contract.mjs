// Cross-platform boundaries; runtime behavior is covered by XCTest on Apple platforms.
import { existsSync, readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
const source = path => {
  const file = new URL('../Permuse/' + path + '.swift', import.meta.url);
  assert.ok(existsSync(file), `Missing ${path}`);
  return readFileSync(file, 'utf8');
};
const model = source('OnDeviceIntelligence');
assert.match(model, /#if canImport\(FoundationModels\)\s+import FoundationModels/);
assert.match(model, /if #available\(iOS 26\.0, \*\).*SystemLanguageModel.default.availability/s);
for (const reason of ['deviceNotEligible', 'appleIntelligenceNotEnabled', 'modelNotReady'])
  assert.ok(model.includes('.' + reason));
assert.match(model, /LanguageModelSession\(instructions:.*await session.respond\(to: input\)/s);
assert.doesNotMatch(model, /PortalClient|URLSession|\.vault|routeProvider|UserDefaults|print\(/);

const flow = source('Core/AIWorkflow');
assert.match(flow, /\[\.research, \.summarize, \.translate, \.createDocument\]/);
assert.match(flow, /case \.webSearch:.*guard let approvedSearch.*await approvedSearch\(input\)/s);
assert.match(flow, /case \.createDocument:.*case .*await generate\(/s);
assert.match(flow, /func accept\(.*reviewed.*sources.*next/s);
assert.doesNotMatch(flow, /PortalClient|URLSession|\.vault|UserDefaults/);

const store = source('WorkflowStore');
assert.match(store, /isExcludedFromBackup = true/);
assert.match(store, /\.atomic, \.completeFileProtection/);
assert.match(store, /try load\(\).*JSONEncoder\(\).encode\(plans\)/s);
assert.doesNotMatch(store, /UserDefaults|WorkflowRun|ResearchAnswer|\.vault/);

const ui = source('LocalIntelligenceView');
assert.match(source('AssistantExploreView'), /LocalIntelligenceView\(\)/);
assert.match(ui, /@EnvironmentObject private var studio: Studio/);
assert.match(ui, /AI Workflows/);
assert.match(ui, /\.onMove/);
assert.match(ui, /\.onDelete/);
assert.match(ui, /try store.save\(plan\)/);
assert.match(ui, /try .*\.accept\(.*reviewed:/);
assert.match(ui, /\.fileExporter\(/);
assert.match(ui, /\.privacyEpoch/);
assert.match(ui, /\.background/);
assert.match(ui, /!studio\.ephemeral/);
assert.match(ui, /Approve web search/);
assert.match(ui, /guard .*approval == .*route.*studio.vault.get.*PortalClient\(\).search/s);
assert.equal(ui.match(/\.search\(/g)?.length, 1);
assert.doesNotMatch(ui, /studio\.(draft|turnInstructions|completeHistory|send\()|URLSession/);

assert.match(ui, /if RequestPolicy.localOnly/);
assert.match(ui, /try RequestPolicy.checkNetwork\(\)\s+let key = try studio.vault.get/);
console.log('Local model isolation, workflow review, protected recipes, consent and export contracts passed.');
