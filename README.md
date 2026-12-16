# CS 智慧語音助理

使用 Flutter 製作的中文語音助理，支援 Android、iOS 與網頁。

線上版：<https://11243039-stack.github.io/flutter_vioce/>

## 功能

| 功能 | 說法範例 | 資料來源 |
| --- | --- | --- |
| 新增行程 | 提醒我明天下午3點開會 | App 內儲存，並同步到系統行事曆（Android / iOS） |
| 查詢行程 | 幫我查明天的行程 | App 與系統行事曆 |
| 天氣 | 台北今天天氣 | WeatherAPI；沒有金鑰時使用 Open-Meteo |
| 匯率 | 1000日圓換台幣 | ExchangeRate-API |
| 旅遊、餐廳推薦 | 推薦花蓮旅遊行程 | App 內建範例資料 |
| AI 自由對話 | 說個笑話 | Google Gemini（需要金鑰） |

## API 金鑰

線上版不含任何金鑰。請點右上角的設定圖示輸入自己的 Gemini 金鑰，金鑰只會存在自己的瀏覽器。

在本機開發時，可以複製 `.env.example` 為 `.env` 並填入金鑰，再執行：

```sh
flutter pub get
flutter run --dart-define-from-file=.env
```

`.env` 已列入 `.gitignore`，請勿提交。

## 測試

```sh
flutter test
```

## 更新 GitHub Pages

網站由 `docs/` 資料夾提供。編譯公開網站時**不要**加上 `--dart-define-from-file`，否則金鑰會寫進公開的 JavaScript：

```sh
flutter build web --release --base-href /flutter_vioce/ --output docs
```
