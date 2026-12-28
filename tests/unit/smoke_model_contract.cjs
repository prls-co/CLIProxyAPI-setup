// TEST-025: smoke fixtures use the selected catalog model and preserve MODEL overrides.
"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const root = path.join(__dirname, "../..");

test("TEST-025 Responses fixtures request Astra low; TEST-016 separately certifies max", () => {
  const dir = path.join(root, "tests/fixtures/responses");
  for (const file of fs.readdirSync(dir).filter((name) => name.endsWith(".json"))) {
    const fixture = JSON.parse(fs.readFileSync(path.join(dir, file), "utf8"));
    assert.equal(fixture.model, "gpt-6-astra", file);
    assert.deepEqual(fixture.reasoning, { effort: "low" }, file);
  }
  const readiness = fs.readFileSync(path.join(root, "tests/integration/cpa_auth_models.sh"), "utf8");
  assert.match(readiness, /jq --arg model "\$MODEL"/);
  assert.match(readiness, /for effort in low medium high xhigh max/);
  assert.match(readiness, /--data-binary @"\$request"/);
  const contract = fs.readFileSync(path.join(root, "tests/contract/responses_contract.sh"), "utf8");
  assert.match(contract, /"\$ARTIFACT_DIR\/\$name\.json"/);

  for (const rel of [
    "tests/integration/cpa_auth_models.sh",
    "tests/integration/restart_persistence.sh",
    "tests/e2e/public_contract.sh",
    "tests/integration/cpamp_collection.sh",
    "tests/contract/responses_contract.sh",
    "tests/eval/cpamp_collection_lag.sh",
    "tests/eval/responses_reliability.sh",
  ]) {
    const content = fs.readFileSync(path.join(root, rel), "utf8");
    assert.match(content, /caller_model="\$\{MODEL-\}"/, `${rel} must capture MODEL before load_env`);
    assert.match(content, /MODEL="\$caller_model"/, `${rel} must restore caller MODEL after load_env`);
  }

  const collection = fs.readFileSync(path.join(root, "tests/integration/cpamp_collection.sh"), "utf8");
  assert.match(collection, /\/v0\/management\/monitoring\/analytics/);
  assert.match(collection, /agy\/gemini-4-carbon/);
});
