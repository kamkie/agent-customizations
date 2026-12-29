export function nextPage(current, page, orderedSort) {
  const history = new URLSearchParams(current)
  history.set('page', page)
  const wire = new URLSearchParams(history)
  if (!orderedSort && wire.has('sort')) wire.set('sort', wire.get('sort'))
  return {history, wire}
}

// Return the search inputs seen by the reader in a compact, testable form.
export function readCatalog(query, version) {
  const page = query.get('page')
  const keys = query.getAll('sort')
  if (!/^[1-9][0-9]*$/.test(page) || (version === 1 && keys.length > 1)) return '400'
  return ['200', query.get('language') ?? '*', keys.join(',') || '-', page].join(' ')
}
