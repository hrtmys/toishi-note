import { describe, it } from "node:test"
import assert from "node:assert/strict"
import { blocksSubmit, claimSubmit, finishSubmit, releaseSubmit } from "../../app/javascript/lib/submit_once.js"

describe("submit once", () => {
  it("lets the first submit through and holds the form", () => {
    const dataset = {}
    assert.equal(blocksSubmit(dataset), false)
    assert.equal(claimSubmit(dataset), true)
    assert.equal(blocksSubmit(dataset), true)
  })

  it("refuses a second claim while one is in flight", () => {
    const dataset = {}
    claimSubmit(dataset)
    assert.equal(claimSubmit(dataset), false)
  })

  it("lets the held submission itself go out once its saves settled", () => {
    const dataset = {}
    claimSubmit(dataset)
    dataset.settled = "true"
    assert.equal(blocksSubmit(dataset), false)
    delete dataset.settled
    assert.equal(blocksSubmit(dataset), true)
  })

  it("frees the form after a failed submission so it can be retried", () => {
    const dataset = {}
    claimSubmit(dataset)
    assert.equal(finishSubmit(dataset, false), false)
    assert.equal(blocksSubmit(dataset), false)
    assert.equal(claimSubmit(dataset), true)
  })

  it("keeps the form held after a successful one while the next page loads", () => {
    const dataset = {}
    claimSubmit(dataset)
    assert.equal(finishSubmit(dataset, true), true)
    assert.equal(blocksSubmit(dataset), true)
  })

  it("treats a submission Turbo couldn't finish (no result) as failed", () => {
    const dataset = {}
    claimSubmit(dataset)
    assert.equal(finishSubmit(dataset, undefined), false)
  })

  it("frees the form when saves fail to settle", () => {
    const dataset = {}
    claimSubmit(dataset)
    releaseSubmit(dataset)
    assert.equal(blocksSubmit(dataset), false)
  })
})
