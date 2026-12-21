import { describe, it } from "node:test"
import assert from "node:assert/strict"
import { customExpiryIso, defaultCustomValue, localInputValue, submitDecision } from "../../app/javascript/lib/temporary_note.js"

// Local-time constructors, so these hold in whatever zone the runner uses.
const now = new Date(2030, 0, 15, 9, 30)

describe("localInputValue", () => {
  it("formats a date for a datetime-local input in the browser's own zone", () => {
    assert.equal(localInputValue(new Date(2030, 0, 5, 7, 8)), "2030-01-05T07:08")
  })

  it("rounds nothing up: seconds are dropped", () => {
    assert.equal(localInputValue(new Date(2030, 11, 31, 23, 59, 59)), "2030-12-31T23:59")
  })
})

describe("defaultCustomValue", () => {
  it("starts the custom field one day ahead", () => {
    assert.equal(defaultCustomValue(now), "2030-01-16T09:30")
  })
})

describe("customExpiryIso", () => {
  it("turns a future local value into an absolute ISO time", () => {
    assert.equal(customExpiryIso("2030-01-16T09:30", now), new Date(2030, 0, 16, 9, 30).toISOString())
  })

  it("refuses a time that is now or past", () => {
    assert.equal(customExpiryIso("2030-01-15T09:30", now), null)
    assert.equal(customExpiryIso("2029-12-31T23:59", now), null)
  })

  it("refuses empty or malformed values", () => {
    for (const value of [ "", null, undefined, "tomorrow", "2030-01-16", "2030-13-45T99:99", "<script>" ]) {
      assert.equal(customExpiryIso(value, now), null, String(value))
    }
  })
})

describe("submitDecision", () => {
  it("submits a duration as is, with no custom time", () => {
    assert.deepEqual(submitDecision({ mode: "server", expiry: "1w", customValue: "", now }), { action: "submit", expiresAt: "" })
  })

  it("submits a valid custom time as ISO", () => {
    const decision = submitDecision({ mode: "server", expiry: "custom", customValue: "2030-02-01T00:00", now })
    assert.deepEqual(decision, { action: "submit", expiresAt: new Date(2030, 1, 1).toISOString() })
  })

  it("refuses an invalid custom time instead of submitting", () => {
    assert.deepEqual(submitDecision({ mode: "server", expiry: "custom", customValue: "", now }), { action: "invalid" })
  })

  it("never submits a browser-only note to the server, whatever the time fields say", () => {
    assert.deepEqual(submitDecision({ mode: "local", expiry: "custom", customValue: "", now }), { action: "local" })
    assert.deepEqual(submitDecision({ mode: "local", expiry: "1w", customValue: "", now }), { action: "local" })
  })
})
