// Client-side counterpart to Rails' t() — for strings a Stimulus
// controller needs at runtime. Backed by the "js" locale subtree,
// serialized per page into <meta name="translations">.

// Read from the meta on each call (parsed only when it changes), because
// a Turbo visit swaps the meta but keeps this module: after signing in
// from the English sign-in page, a Japanese account must get Japanese.
let source = null
let translations = {}

function currentTranslations() {
  const content = document.querySelector('meta[name="translations"]')?.content || "{}"
  if (content !== source) {
    source = content
    try {
      translations = JSON.parse(content)
    } catch (_) {
      translations = {}
    }
  }
  return translations
}

// Dotted path into the object above, with Rails-style %{name}
// interpolation. Falls back to the path itself if a key is missing,
// rather than throwing mid-handler.
export function t(path, replacements = {}) {
  const template = path.split(".").reduce((value, key) => value?.[key], currentTranslations()) ?? path

  return Object.entries(replacements).reduce(
    (result, [key, value]) => result.replaceAll(`%{${key}}`, value),
    template
  )
}
