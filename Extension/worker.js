let host
const tabs = new Map()
chrome.runtime.onConnect.addListener(port => {
  const sender = port.sender
  if (sender?.origin !== 'https://music.youtube.com' || sender.frameId !== 0 || !sender.tab) return port.disconnect()
  const tab = sender.tab.id
  tabs.set(tab, port)
  port.onDisconnect.addListener(() => {
    if (tabs.get(tab) === port) tabs.delete(tab)
    if (!tabs.size && host) { host.disconnect(); host = null }
  })
  port.onMessage.addListener(data => {
    if (tabs.get(tab) !== port) return
    if (!host) {
      const channel = chrome.runtime.connectNative('local.zero.orbit.music')
      host = channel
      channel.onDisconnect.addListener(() => {
        if (chrome.runtime.lastError) console.warn(chrome.runtime.lastError.message)
        if (host === channel) host = null
      })
      channel.onMessage.addListener(reply => {
        if (reply.refresh) {
          for (const client of tabs.values()) client.postMessage({refresh:true})
        } else tabs.get(reply.tab)?.postMessage(reply)
      })
    }
    host.postMessage({...data, tab})
  })
})
