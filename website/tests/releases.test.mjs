import test from "node:test";
import assert from "node:assert/strict";
import { normalizeStableReleases, getLatestStableRelease } from "../lib/github.ts";

const tag = "v0.9.0";
const assets = ["NexRoute-0.9.0-win-x64.zip", "NexRoute-0.9.0-win-x64.zip.sha256", "NexRoute-0.9.0-validation.json", "NexRoute-0.9.0-validation.md"].map(name => ({
  name, size: 10, browser_download_url: `https://github.com/Onmaynec/NexRoute/releases/download/${tag}/${name}`,
}));
const release = { tag_name: tag, draft: false, prerelease: false, assets };
test("accepts only stable canonical metadata and all four matching assets", () => {
  const values = normalizeStableReleases([{...release, draft: true}, {...release, prerelease:true}, {...release, tag_name:"latest"}, release]);
  assert.equal(values.length, 1);
  assert.equal(values[0].archive.name, assets[0].name);
  assert.equal(values[0].checksum.name, assets[1].name);
});
test("rejects incomplete, wrong-version, foreign-URL and ambiguous downloads", () => {
  for (const bad of [assets.slice(0, 3), [{...assets[0], browser_download_url:"https://example.org/a.zip"}, ...assets.slice(1)], [...assets, assets[0]], [{...assets[0],name:"NexRoute-0.8.0-win-x64.zip"}, ...assets.slice(1)]]) {
    const [result] = normalizeStableReleases([{...release, assets:bad}]);
    assert.equal(result.archive, null);
    assert.equal(result.checksum, null);
  }
  assert.deepEqual(normalizeStableReleases({message:"rate-limited"}), []);
});
test("uses latest endpoint and fails closed on API errors", async () => {
  const original = globalThis.fetch;
  try {
    globalThis.fetch = async (url) => {
      assert.match(url, /\/releases\/latest$/);
      return {ok:true, json:async()=>release};
    };
    assert.equal((await getLatestStableRelease()).version, "0.9.0");
    globalThis.fetch = async () => ({ok:false});
    assert.equal(await getLatestStableRelease(), null);
    globalThis.fetch = async () => { throw Error("offline"); };
    assert.equal(await getLatestStableRelease(), null);
  } finally { globalThis.fetch = original; }
});
