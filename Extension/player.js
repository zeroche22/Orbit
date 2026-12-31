(() => {
  let port, timer
  function read() {
    const video = document.querySelector('video')
    const bar = document.querySelector('ytmusic-player-bar')
    if (!video || !bar) return
    const meta = navigator.mediaSession?.metadata
    const title = bar.querySelector('.title')?.textContent.trim() || meta?.title
    if (!title) return
    const artist = bar.querySelector('.byline')?.textContent.split('•')[0].trim() || meta?.artist || ''
    const img = bar.querySelector('img.image, .thumbnail-image-wrapper img, #thumbnail img')
    const art = img?.currentSrc || img?.src || meta?.artwork?.at(-1)?.src || ''
    const duration = Number.isFinite(video.duration) ? video.duration : 0
    const key = JSON.stringify([title,artist,video.currentSrc])
    return {title,artist,art,duration,position:video.currentTime,playing:!video.paused && !video.ended,rate:video.playbackRate,key}
  }
  function send() {
    const data = read()
    if (!data || !port) return
    port.postMessage(data)
  }
  function connect() {
    if (!chrome.runtime?.id) return
    port = chrome.runtime.connect({name:'music'})
    port.onDisconnect.addListener(() => {
      port = null
      clearInterval(timer)
      setTimeout(connect,2000)
    })
    port.onMessage.addListener(({key,action,seconds,refresh}) => {
      if (refresh) return send()
      const current = read()
      if (!current || current.key !== key) return
      if (action === 'seek' || !action) {
        if (!Number.isFinite(seconds) || !current.duration) return
        document.querySelector('video').currentTime = Math.min(current.duration,Math.max(0,seconds))
      } else {
        const controls = {previous:'.previous-button', next:'.next-button', toggle:'#play-pause-button'}
        if (!Object.hasOwn(controls, action)) return
        const button = document.querySelector('ytmusic-player-bar ' + controls[action] + ' button')
        if (!button || button.disabled) return
        button.click()
      }
      send()
    })
    timer = setInterval(send,2000)
    send()
  }
  for (const event of ['playing','pause','seeked','loadedmetadata','durationchange','ratechange','ended','emptied'])
    document.addEventListener(event,send,true)
  connect()
})()
