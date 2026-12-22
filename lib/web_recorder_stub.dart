// 非 Web 平台沒有瀏覽器錄音，這些函式不會被呼叫
bool webRecorderSupported() => false;

Future<void> webRecorderStart() async =>
    throw UnsupportedError('只有 Web 版支援錄音模式');

Future<String> webRecorderStop() async =>
    throw UnsupportedError('只有 Web 版支援錄音模式');

void webRecorderCancel() {}

void webTtsUnlock() {}

Future<String> webTtsSpeak(String text) async => 'unsupported';

void webTtsStop() {}
