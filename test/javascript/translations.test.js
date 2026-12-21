import "./helpers/jsdom_setup.js"
import { describe, it, beforeEach } from "node:test"
import assert from "node:assert/strict"
import { t } from "../../app/javascript/lib/translations.js"

function setMeta(strings) {
  document.head.querySelector('meta[name="translations"]')?.remove()
  const meta = document.createElement("meta")
  meta.name = "translations"
  meta.content = JSON.stringify(strings)
  document.head.append(meta)
}

describe("t", () => {
  beforeEach(() => setMeta({ copied: "Copied.", greet: "Hi %{name}" }))

  it("looks up a dotted path and interpolates", () => {
    assert.equal(t("copied"), "Copied.")
    assert.equal(t("greet", { name: "Ann" }), "Hi Ann")
    assert.equal(t("missing.key"), "missing.key")
  })

  it("follows the meta a Turbo visit swapped in, such as after signing in", () => {
    assert.equal(t("copied"), "Copied.")
    setMeta({ copied: "コピーしました。" })
    assert.equal(t("copied"), "コピーしました。")
  })

  it("treats an unreadable meta as empty instead of throwing", () => {
    document.head.querySelector('meta[name="translations"]').content = "{"
    assert.equal(t("copied"), "copied")
  })
})
