import {
  BlobSource, BufferTarget, CanvasSink, Conversion, Input, MATROSKA, MP4,
  Mp4OutputFormat, Output, QTFF, WEBM, WebMOutputFormat, canEncodeAudio, canEncodeVideo,
} from 'mediabunny'

const profiles = {
  sharp: { fraction: 0.82, longEdge: 3840, shortEdge: 2160 },
  balanced: { fraction: 0.62, longEdge: 3840, shortEdge: 2160 },
  small: { fraction: 0.36, longEdge: 1920, shortEdge: 1080 },
}
const minVideoRate = 70_000
const audioRate = 112_000
const even = (n) => Math.max(2, Math.floor(n / 2) * 2)
const message = (text) => self.postMessage({ type: 'status', text })

async function sendPoster(track) {
  if (!globalThis.OffscreenCanvas) return
  try {
    const time = await track.getFirstTimestamp()
    const frame = await new CanvasSink(track, { width: 240 }).getCanvas(time)
    if (frame?.canvas instanceof OffscreenCanvas) {
      const bitmap = frame.canvas.transferToImageBitmap()
      self.postMessage({ type: 'poster', bitmap }, [bitmap])
    }
  } catch {
    // An unavailable preview does not prevent an export.
  }
}

async function pickFormat(audio, width, height) {
  const settings = { width, height, bitrate: 500_000 }
  const canAac = audio && await canEncodeAudio('aac', { numberOfChannels: 2, sampleRate: 48000, bitrate: audioRate })
  const canCopyAac = audio && await audio.getCodec() === 'aac'
  if ((!audio || canAac || canCopyAac) && await canEncodeVideo('avc', settings)) {
    return { video: 'avc', audio: canAac ? 'aac' : undefined, extension: 'mp4',
      format: () => new Mp4OutputFormat({ fastStart: 'in-memory' }) }
  }
  if (audio && !(await canEncodeAudio('opus', { numberOfChannels: 2, sampleRate: 48000, bitrate: audioRate }))) {
    return null
  }
  for (const codec of ['vp9', 'vp8']) {
    if (await canEncodeVideo(codec, settings)) {
      return { video: codec, audio: 'opus', extension: 'webm', format: () => new WebMOutputFormat() }
    }
  }
  return null
}

async function compress(file, quality, targetMB) {
  if (!globalThis.VideoEncoder || !globalThis.VideoDecoder) {
    throw new Error('Video encoding is unavailable here. Try a current version of Chrome, Edge, or Safari.')
  }
  const input = new Input({ source: new BlobSource(file), formats: [MP4, QTFF, WEBM, MATROSKA] })
  try {
    const [video, audio] = await Promise.all([input.getPrimaryVideoTrack(), input.getPrimaryAudioTrack()])
    if (!video) throw new Error('This file has no video track. Try an MP4, MOV, WebM, or MKV video.')
    if (!(await video.canDecode())) throw new Error('This browser can’t read the video codec. Try the file in another browser or use Lessen for Mac.')
    const [originalWidth, originalHeight, end, start] = await Promise.all([
      video.getDisplayWidth(), video.getDisplayHeight(), input.computeDuration([video, audio].filter(Boolean)),
      input.getFirstTimestamp([video, audio].filter(Boolean)),
    ])
    const duration = end - Math.max(0, start)
    if (!Number.isFinite(duration) || duration <= 0) throw new Error('This video doesn’t have a readable duration.')

    const profile = profiles[quality] ?? profiles.balanced
    const initialScale = Math.min(1, profile.longEdge / Math.max(originalWidth, originalHeight),
      profile.shortEdge / Math.min(originalWidth, originalHeight))
    const limit = Math.min(file.size - 1, targetMB ? targetMB * 1_000_000 : Infinity)
    const estimatedAudio = audio ? 192_000 : 0
    const budget = (limit * 8 * 0.95 / duration) - estimatedAudio
    if (targetMB && targetMB * 1_000_000 < file.size && budget < minVideoRate) {
      throw new Error('This video is too long for that target size. Try a larger limit or Auto.')
    }
    const sourceRate = Math.max(minVideoRate, (file.size * 8 / duration) - estimatedAudio)
    let bitrate = Math.max(minVideoRate, Math.floor(Math.min(budget, sourceRate * profile.fraction)))
    let scale = initialScale
    await sendPoster(video)

    for (let attempt = 0; attempt < 3; attempt++) {
      const width = even(originalWidth * scale)
      const height = even(originalHeight * scale)
      const encoding = await pickFormat(audio, width, height)
      if (!encoding) {
        scale *= 0.65
        message('Trying a smaller resolution…')
        continue
      }
      const target = new BufferTarget()
      const output = new Output({ format: encoding.format(), target })
      const conversion = await Conversion.init({
        input, output, tracks: 'primary', tags: {}, showWarnings: false,
        video: { codec: encoding.video, width, height, fit: 'contain', bitrate,
          keyFrameInterval: 4, allowTransformationMetadata: false },
        audio: encoding.audio ? { codec: encoding.audio, bitrate: audioRate, numberOfChannels: 2, sampleRate: 48000 } : {},
      })
      if (!conversion.isValid || !conversion.utilizedTracks.includes(video) ||
        (audio && !conversion.utilizedTracks.includes(audio))) {
        throw new Error('This browser can’t export this video with its audio. Try another browser or the Mac app.')
      }
      message(attempt === 0 ? 'Compressing your video…' : 'Adjusting the file size…')
      conversion.onProgress = (fraction) => self.postMessage({ type: 'progress', fraction, attempt })
      await conversion.execute()
      const buffer = target.buffer
      if (!buffer?.byteLength) throw new Error('The browser returned an empty file. Try a different quality setting.')
      if (buffer.byteLength <= limit) {
        self.postMessage({ type: 'done', buffer, extension: encoding.extension }, [buffer])
        return
      }
      bitrate = Math.max(minVideoRate, Math.floor(bitrate * Math.min(0.74, limit / buffer.byteLength * 0.85)))
      scale *= 0.76
    }
    throw new Error(targetMB
      ? 'Couldn’t reach that target size while keeping the video and audio. Try a larger limit.'
      : 'This video is already tightly compressed. Try the Smallest preset or keep the original.')
  } finally {
    input.dispose()
  }
}

self.onmessage = async ({ data: { file, quality, targetMB } }) => {
  try {
    await compress(file, quality, targetMB)
  } catch (error) {
    const details = error instanceof Error ? error.message : ''
    const text = details && !/^(Encoding|Decoding)Error:/.test(details) ? details : 'This video couldn’t be compressed.'
    self.postMessage({ type: 'error', text })
  }
}
