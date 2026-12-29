import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import vm from "node:vm";

const source = (
  await readFile(
    new URL(
      "../../app/javascript/controllers/insight_app_handoff_controller.js",
      import.meta.url,
    ),
    "utf8",
  )
)
  .replace(/^import .*;\n/m, "")
  .replace(
    "export default class extends Controller",
    "globalThis.InsightAppHandoffController = class extends Controller",
  );

function makeClassList(initial = []) {
  const set = new Set(initial);
  return {
    add: (name) => set.add(name),
    remove: (name) => set.delete(name),
    contains: (name) => set.has(name),
  };
}

function runController({
  href,
  userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)",
  platform = "iPhone",
  maxTouchPoints = 5,
  assignImpl,
} = {}) {
  const assigned = [];
  const replaced = [];
  const bannerTarget = { classList: makeClassList(["hidden"]) };
  const linkTarget = { href: "sureapp://insights" };

  const context = vm.createContext({
    Controller: class {},
    URL,
    navigator: { userAgent, platform, maxTouchPoints },
    window: {
      location: {
        href,
        assign: (target) => {
          assigned.push(target);
          if (assignImpl) assignImpl(target);
        },
      },
      history: {
        state: { idx: 0 },
        replaceState: (_state, _title, nextUrl) => replaced.push(nextUrl),
      },
    },
  });

  vm.runInContext(source, context);
  const instance = new context.InsightAppHandoffController();
  instance.bannerTarget = bannerTarget;
  instance.linkTarget = linkTarget;
  instance.connect();

  return { instance, bannerTarget, linkTarget, assigned, replaced };
}

test("iOS push arrival with insight UUID reveals banner, strips from=push, and opens deep link", () => {
  const uuid = "123e4567-e89b-12d3-a456-426614174000";
  const result = runController({
    href: `https://sure.example/insights?from=push#insight_${uuid}`,
  });

  assert.equal(result.bannerTarget.classList.contains("hidden"), false);
  assert.equal(result.linkTarget.href, `sureapp://insights/${uuid}`);
  assert.deepEqual(result.replaced, [`/insights#insight_${uuid}`]);
  assert.deepEqual(result.assigned, [`sureapp://insights/${uuid}`]);
});

test("iOS push arrival without hash or with malformed hash falls back to sureapp://insights", () => {
  for (const href of [
    "https://sure.example/insights?from=push",
    "https://sure.example/insights?from=push#insight_not-a-uuid",
  ]) {
    const result = runController({ href });
    assert.equal(result.bannerTarget.classList.contains("hidden"), false);
    assert.equal(result.linkTarget.href, "sureapp://insights");
    assert.deepEqual(result.assigned, ["sureapp://insights"]);
  }
});

test("non-iOS push arrival does nothing", () => {
  const result = runController({
    href: "https://sure.example/insights?from=push#insight_123e4567-e89b-12d3-a456-426614174000",
    userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
    platform: "MacIntel",
    maxTouchPoints: 0,
  });

  assert.equal(result.bannerTarget.classList.contains("hidden"), true);
  assert.deepEqual(result.replaced, []);
  assert.deepEqual(result.assigned, []);
});

test("iOS arrival without from=push does nothing", () => {
  const result = runController({
    href: "https://sure.example/insights#insight_123e4567-e89b-12d3-a456-426614174000",
  });

  assert.equal(result.bannerTarget.classList.contains("hidden"), true);
  assert.deepEqual(result.replaced, []);
  assert.deepEqual(result.assigned, []);
});

test("disconnect re-hides the banner", () => {
  const result = runController({
    href: "https://sure.example/insights?from=push",
  });

  assert.equal(result.bannerTarget.classList.contains("hidden"), false);
  result.instance.disconnect();
  assert.equal(result.bannerTarget.classList.contains("hidden"), true);
});
