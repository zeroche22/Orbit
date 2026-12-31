const assert = require('node:assert/strict')
const vm = require('node:vm')
const fs = require('node:fs')
const video = { duration: 180, currentTime: 15, currentSrc: 'track1', playbackRate: 1 }
let reply, sample, heartbeat
const events = {}
const clicks = []
const port = {
  onDisconnect: { addListener() {} },
  onMessage: { addListener(fn) { reply = fn } },
  postMessage(message) { sample = message }
}
vm.runInNewContext(fs.readFileSync('Extension/player.js', 'utf8'), {
  chrome: { runtime: { id: 'test', connect: () => port } },
  navigator: {mediaSession: {metadata: {title: 'Track', artist: 'Artist'}}},
  document: {
    addEventListener(name, fn) { events[name] = fn },
    querySelector(selector) {
      if (selector === 'video') return video
      if (selector === 'ytmusic-player-bar') return {querySelector: () => null}
      return {click: () => clicks.push(selector)}
    }
  },
  setInterval(fn, ms) { heartbeat = fn; assert.equal(ms, 2000) }
})
const key = sample.key
video.paused = true
events.pause()
assert.equal(sample.playing, false)
video.currentTime = 16
reply({refresh:true})
assert.equal(sample.position, 16)
video.paused = false
heartbeat()
assert.equal(sample.playing, true)
for (const action of ['next', 'previous', 'toggle', 'unknown']) reply({key, action})
assert.deepEqual(clicks, ['.next-button', '.previous-button', '#play-pause-button'].map(s => 'ytmusic-player-bar ' + s + ' button'))
reply({key, action:'seek', seconds: 120})
assert.equal(video.currentTime, 120)
video.currentSrc = 'track2'
reply({key, action:'next'})
reply({key, action:'seek', seconds: 0})
assert.equal(clicks.length, 3)
assert.equal(video.currentTime, 120)
console.log('Transport and stale track checks passed')
