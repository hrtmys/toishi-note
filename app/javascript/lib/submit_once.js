// One submission at a time for a form that creates or moves a note
// (docs/product/temporary-note.md §5-§7): a second click or Enter in flight
// would make a second copy. The state is the form's dataset, so every
// controller on the form sees the same flag.

// Taken by the first submit; false when one is already in flight.
export function claimSubmit(dataset) {
  if (dataset.submitPending) return false
  dataset.submitPending = "true"
  return true
}

export function releaseSubmit(dataset) {
  delete dataset.submitPending
}

// A submit dispatched by the form's own controller after it settled the
// note's saves (requestSubmit) is the held submission going out, not a second one.
export function blocksSubmit(dataset) {
  return Boolean(dataset.submitPending) && !dataset.settled
}

// turbo:submit-end: a failure frees the form for a retry; a success keeps it
// held while the page it redirected to loads. Returns whether it is still held.
export function finishSubmit(dataset, success) {
  if (success) {
    dataset.submitPending = "true"
  } else {
    releaseSubmit(dataset)
  }
  return Boolean(dataset.submitPending)
}
