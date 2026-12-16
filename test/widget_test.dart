import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:voice_assistant_app/api_services.dart';
import 'package:voice_assistant_app/main.dart';

void main() {
  test('新增行事曆意圖解析', () {
    final intent = AssistantEngine.parse('提醒我明天下午3點開會');
    expect(intent.type, IntentType.addCalendar);
    expect(intent.entities['title'], '開會');
    expect(intent.entities['timeLabel'], contains('明天下午3點'));
  });

  test('查詢行事曆意圖解析', () {
    final intent = AssistantEngine.parse('查詢行事曆');
    expect(intent.type, IntentType.queryCalendar);
  });

  test('天氣查詢意圖解析', () {
    final intent = AssistantEngine.parse('台北今天天氣如何');
    expect(intent.type, IntentType.weather);
    expect(intent.entities['city'], '台北');
  });

  test('天氣查詢未指定城市時預設台北', () {
    final intent = AssistantEngine.parse('今天天氣怎麼樣');
    expect(intent.type, IntentType.weather);
    expect(intent.entities['city'], '台北');
  });

  test('匯率換算意圖解析', () {
    final intent = AssistantEngine.parse('1000日圓換台幣');
    expect(intent.type, IntentType.exchange);
    expect(intent.entities['from'], 'JPY');
    expect(intent.entities['to'], 'TWD');
    expect(intent.entities['amount'], '1000.0');
  });

  test('無法辨識的句子回傳 unknown', () {
    final intent = AssistantEngine.parse('說個笑話');
    expect(intent.type, IntentType.unknown);
  });

  test('查詢指定日期的行程', () {
    final intent = AssistantEngine.parse('幫我查明天的行程');
    expect(intent.type, IntentType.queryCalendar);
    expect(intent.entities['day'], '明天');
  });

  test('口語時間轉成 DateTime', () {
    final now = DateTime(2026, 12, 15, 10, 0);
    final time = AssistantEngine.parseTimeLabel('明天下午3點', now: now);
    expect(time, DateTime(2026, 12, 16, 15, 0));

    final time2 = AssistantEngine.parseTimeLabel('下週一早上9點半', now: now);
    expect(time2, DateTime(2026, 12, 21, 9, 30));
  });

  test('resolveDay 解析今天與後天', () {
    final now = DateTime(2026, 12, 15, 10, 0);
    expect(AssistantEngine.resolveDay('今天', now: now), DateTime(2026, 12, 15));
    expect(AssistantEngine.resolveDay('後天', now: now), DateTime(2026, 12, 17));
  });

  test('中文數字與星期的說法', () {
    final intent = AssistantEngine.parse('提醒我明天下午三點半開會');
    expect(intent.entities['title'], '開會');
    expect(intent.entities['timeLabel'], '明天下午3點半');
    expect(AssistantEngine.normalize('十二月二十五日'), '12月25日');
    expect(AssistantEngine.normalize('下星期一'), '下週一');
    expect(AssistantEngine.normalize('下禮拜天'), '下週日');
    expect(AssistantEngine.normalize('下週天氣'), '下週天氣');
  });

  test('特殊時段', () {
    final now = DateTime(2026, 12, 15, 10);
    DateTime? at(String s) => AssistantEngine.parseTimeLabel(s, now: now);
    expect(at('今天晚上12點'), DateTime(2026, 12, 16));
    expect(at('今天中午12點'), DateTime(2026, 12, 15, 12));
    expect(at('今天中午1點'), DateTime(2026, 12, 15, 13));
    expect(at('明天下午3點20分'), DateTime(2026, 12, 16, 15, 20));
    expect(at('明天晚上'), DateTime(2026, 12, 16, 19));
  });

  test('「明天有行程嗎」是查詢，「推薦花蓮旅遊行程」是旅遊', () {
    expect(AssistantEngine.parse('明天有行程嗎').type, IntentType.queryCalendar);
    expect(AssistantEngine.parse('推薦花蓮旅遊行程').type, IntentType.recommendTravel);
  });

  test('小額匯率不會變成 0', () {
    expect(ApiServices.trimNumber(0.0012), '0.0012');
    expect(ApiServices.trimNumber(100), '100');
  });

  group('API', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await ApiServices.saveKeys(gemini: 'g', weather: 'w');
    });

    http.Response json(Object body) =>
        http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

    test('WeatherAPI 失敗時改用 Open-Meteo', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'api.weatherapi.com') return http.Response('', 403);
        return json({
          'current': {
            'time': '2026-12-16T23:00',
            'temperature_2m': 19.9,
            'relative_humidity_2m': 89,
            'apparent_temperature': 21,
            'weather_code': 3,
            'wind_speed_10m': 12.5,
          },
          'daily': {
            'time': ['2026-12-16'],
            'weather_code': [61],
            'temperature_2m_max': [24],
            'temperature_2m_min': [17],
            'precipitation_probability_max': [40],
          },
        });
      });
      final data = await ApiServices.fetchWeather('台北', client: client);
      expect(data['source'], 'Open-Meteo');
      expect(data['weather'], '陰天');
      expect(data['day1'], '今天 12/16　小雨　17~24°C　降雨 40%');
    });

    test('Gemini 忙線時換下一個模型', () async {
      var calls = 0;
      final client = MockClient((req) async {
        if (++calls == 1) return http.Response('{}', 503);
        return json({
          'candidates': [
            {
              'content': {
                'parts': [
                  {'text': '你好'},
                ],
              },
            },
          ],
        });
      });
      expect(await ApiServices.askLlm('嗨', client: client), '你好');
      expect(calls, 2);
    });

    test('金鑰無效時不重試', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return http.Response('{}', 403);
      });
      await expectLater(
        ApiServices.askLlm('嗨', client: client),
        throwsA(isA<ApiException>()),
      );
      expect(calls, 1);
    });
  });
}
