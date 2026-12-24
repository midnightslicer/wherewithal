// Stimulus controllers only some pages use, fetched the first time a page
// has one (esbuild splits each into its own file). `loaders` maps the name
// in data-controller to a function that imports and registers it. Watches
// for them as Stimulus does, so one that arrives in a Turbo frame, a stream
// or a morph is found too.
export function registerLazily(application, loaders) {
  const waiting = new Map(Object.entries(loaders))

  const look = () => {
    for (const [name, load] of waiting) {
      if (!document.querySelector(`[data-controller~="${name}"]`)) continue
      waiting.delete(name)
      load(application).catch((error) => {
        // Offline, or mid-deploy: the next change to the page tries again.
        waiting.set(name, load)
        console.warn(`Couldn't load ${name}`, error)
      })
    }
    if (waiting.size === 0) observer.disconnect()
  }

  const observer = new MutationObserver(look)
  observer.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ["data-controller"] })
  look()
}
