// Web 版：呼叫 web/voice_recorder.js 提供的 window.voiceRecorder
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

JSObject? get _recorder => globalContext.has('voiceRecorder')
    ? globalContext['voiceRecorder'] as JSObject
    : null;

bool webRecorderSupported() {
  final r = _recorder;
  if (r == null) return false;
  return r.callMethod<JSBoolean>('supported'.toJS).toDart;
}

Future<void> webRecorderStart() async {
  final r = _recorder;
  if (r == null) throw StateError('voice_recorder.js 沒有載入');
  await r.callMethod<JSPromise<JSAny?>>('start'.toJS).toDart;
}

/// 停止錄音，回傳 16kHz 單聲道 WAV 的 base64
Future<String> webRecorderStop() async {
  final r = _recorder;
  if (r == null) throw StateError('voice_recorder.js 沒有載入');
  final result = await r.callMethod<JSPromise<JSString>>('stop'.toJS).toDart;
  return result.toDart;
}

void webRecorderCancel() {
  _recorder?.callMethod<JSAny?>('cancel'.toJS);
}

// ---------- 語音播報（web/voice_recorder.js 的 window.voiceTts） ----------
JSObject? get _tts => globalContext.has('voiceTts')
    ? globalContext['voiceTts'] as JSObject
    : null;

void webTtsUnlock() {
  _tts?.callMethod<JSAny?>('unlock'.toJS);
}

/// 播報文字，結束時回傳 'end' / 'error: ...' / 'timeout'
Future<String> webTtsSpeak(String text) async {
  final t = _tts;
  if (t == null) return 'voiceTts not loaded';
  final r = await t.callMethod<JSPromise<JSString>>('speak'.toJS, text.toJS).toDart;
  return r.toDart;
}

void webTtsStop() {
  _tts?.callMethod<JSAny?>('stop'.toJS);
}
