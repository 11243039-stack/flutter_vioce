// 錄音工具（給 iPhone 用）：iOS 的 Web Speech API 用過一次就收不到聲音，
// 改用一般錄音（getUserMedia + MediaRecorder），錄完轉成 16kHz 單聲道 WAV（base64）
// 交給 Gemini 轉文字。Flutter 端透過 window.voiceRecorder 呼叫。
(function () {
  let stream = null;
  let recorder = null;
  let chunks = [];

  function release() {
    if (stream) {
      stream.getTracks().forEach((t) => t.stop());
      stream = null;
    }
  }

  function supported() {
    return !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia && window.MediaRecorder);
  }

  async function start() {
    if (recorder && recorder.state === 'recording') return;
    stream = await navigator.mediaDevices.getUserMedia({
      audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
    });
    chunks = [];
    const types = ['audio/mp4', 'audio/webm;codecs=opus', 'audio/webm', 'audio/ogg'];
    const mime = types.find((t) => MediaRecorder.isTypeSupported && MediaRecorder.isTypeSupported(t));
    recorder = mime ? new MediaRecorder(stream, { mimeType: mime }) : new MediaRecorder(stream);
    recorder.ondataavailable = (e) => {
      if (e.data && e.data.size) chunks.push(e.data);
    };
    recorder.start(250);
  }

  function stop() {
    return new Promise((resolve, reject) => {
      const rec = recorder;
      if (!rec) {
        reject(new Error('not recording'));
        return;
      }
      rec.onstop = async () => {
        release();
        recorder = null;
        try {
          const blob = new Blob(chunks, { type: rec.mimeType || 'audio/mp4' });
          chunks = [];
          resolve(await toWavBase64(blob));
        } catch (e) {
          reject(e);
        }
      };
      rec.stop();
    });
  }

  function cancel() {
    if (recorder) {
      recorder.onstop = null;
      try { recorder.stop(); } catch (_) {}
      recorder = null;
    }
    chunks = [];
    release();
  }

  async function toWavBase64(blob) {
    const data = await blob.arrayBuffer();
    if (!data.byteLength) throw new Error('沒有錄到聲音');
    const AC = window.AudioContext || window.webkitAudioContext;
    const ctx = new AC();
    let audio;
    try {
      audio = await new Promise((res, rej) => ctx.decodeAudioData(data, res, rej));
    } finally {
      if (ctx.close) ctx.close();
    }
    // 轉成 16kHz 單聲道
    const rate = 16000;
    const length = Math.max(1, Math.ceil(audio.duration * rate));
    const OAC = window.OfflineAudioContext || window.webkitOfflineAudioContext;
    const off = new OAC(1, length, rate);
    const src = off.createBufferSource();
    src.buffer = audio;
    src.connect(off.destination);
    src.start(0);
    const rendered = await off.startRendering();
    return encodeWavBase64(rendered.getChannelData(0), rate);
  }

  function encodeWavBase64(samples, rate) {
    const buf = new ArrayBuffer(44 + samples.length * 2);
    const v = new DataView(buf);
    const str = (o, s) => { for (let i = 0; i < s.length; i++) v.setUint8(o + i, s.charCodeAt(i)); };
    str(0, 'RIFF'); v.setUint32(4, 36 + samples.length * 2, true); str(8, 'WAVE');
    str(12, 'fmt '); v.setUint32(16, 16, true); v.setUint16(20, 1, true); v.setUint16(22, 1, true);
    v.setUint32(24, rate, true); v.setUint32(28, rate * 2, true); v.setUint16(32, 2, true); v.setUint16(34, 16, true);
    str(36, 'data'); v.setUint32(40, samples.length * 2, true);
    for (let i = 0; i < samples.length; i++) {
      const s = Math.max(-1, Math.min(1, samples[i]));
      v.setInt16(44 + i * 2, s < 0 ? s * 0x8000 : s * 0x7fff, true);
    }
    const bytes = new Uint8Array(buf);
    let bin = '';
    for (let i = 0; i < bytes.length; i += 0x8000) {
      bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
    }
    return btoa(bin);
  }

  window.voiceRecorder = { supported, start, stop, cancel };
})();

// 語音播報（給 Web 用）：每次建立新的 utterance、正常語速；
// iPhone 只允許使用者按按鈕時開始的播報，所以按麥克風時先 unlock()
(function () {
  const synth = window.speechSynthesis;
  let unlocked = false;

  function pickVoice() {
    const voices = synth.getVoices();
    const norm = (l) => (l || '').replace('_', '-').toLowerCase();
    return voices.find((v) => norm(v.lang) === 'zh-tw') ||
      voices.find((v) => norm(v.lang).startsWith('zh-hant')) ||
      voices.find((v) => norm(v.lang).startsWith('zh')) || null;
  }

  function unlock() {
    if (!synth || unlocked) return;
    unlocked = true;
    const u = new SpeechSynthesisUtterance(' ');
    u.volume = 0;
    synth.speak(u);
  }

  function stop() {
    if (synth && (synth.speaking || synth.pending)) synth.cancel();
  }

  function speak(text) {
    return new Promise((resolve) => {
      if (!synth) { resolve('no speechSynthesis'); return; }
      if (!text || !text.trim()) { resolve('empty'); return; }
      stop();
      const u = new SpeechSynthesisUtterance(text);
      u.lang = 'zh-TW';
      const v = pickVoice();
      if (v) u.voice = v;
      u.rate = 1.0;
      u.pitch = 1.0;
      let done = false;
      const finish = (r) => { if (!done) { done = true; clearTimeout(timer); resolve(r); } };
      const timer = setTimeout(() => finish('timeout'), 8000 + text.length * 400);
      u.onstart = () => console.log('[tts] start');
      u.onend = () => finish('end');
      u.onerror = (e) => finish('error: ' + e.error);
      synth.speak(u);
    });
  }

  window.voiceTts = { unlock, speak, stop };
})();
