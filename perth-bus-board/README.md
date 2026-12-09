# 珀斯巴士到站牌 (Perth bus stop board)

自動定位，搵你最近嘅巴士站，顯示下一班車嘅路線、方向（往邊度）同幾多分鐘到站。

## 點用

需要 Python 3.9 或以上，唔使裝其他套件。

```bash
cd perth-bus-board
python3 server.py
```

第一次執行會下載 Transperth 公開嘅 GTFS 時間表（約幾十 MB），再建立索引，大約一兩分鐘。之後每 7 日自動更新一次。

然後用瀏覽器開 http://localhost:8000 ，再允許定位。

- 最近嘅站顯示喺黃色站牌度，附近其他站排喺下面，㩒一下就可以轉站。
- 每行係一條路線同一個方向：左邊係路線號碼，中間係「往 …」，右邊係下一班車仲有幾多分鐘，下面細字係之後幾班。
- 定位唔到嘅話，可以輸入站號（站牌上嘅五位數字）或者站名。
- 每 30 秒自動更新。

## 手機用

手機瀏覽器只會喺 `https://` 或 `localhost` 先畀網頁定位。喺同一個 Wi-Fi 用 `http://電腦IP:8000` 打開嘅話，定位會被擋，但係仍然可以輸入站號。想喺手機自動定位，可以用 https 隧道（例如 Cloudflare Tunnel 或 ngrok），或者擺上有 https 嘅主機。

## 到站時間係時間表定係實時？

預設係**時間表時間**。Transperth 冇公開嘅 GTFS-Realtime 數據。如果你有一個 GTFS-Realtime TripUpdates feed（例如向 PTA 申請到嘅），可以咁開實時：

```bash
pip install gtfs-realtime-bindings
GTFS_RT_URL="https://…/tripupdates" GTFS_RT_HEADER="x-api-key: 你的key" python3 server.py
```

開咗之後，到站時間會計埋延誤，取消咗嘅班次會劃線。

## 設定

| 環境變數 | 用途 | 預設 |
|---|---|---|
| `PORT` | 端口 | `8000` |
| `GTFS_URL` | 時間表 zip 下載網址 | Transperth 公開 feed |
| `GTFS_ZIP` | 用本地 zip，唔下載 | — |
| `GTFS_MAX_AGE_DAYS` | 幾多日重建一次索引 | `7` |
| `GTFS_RT_URL` / `GTFS_RT_HEADER` | 實時 feed 同認證 header | — |

## API

- `GET /api/nearby?lat=…&lon=…`：最近 8 個巴士站（距離、方位）
- `GET /api/departures?stop=<stop_id>&window=90`：未來 90 分鐘嘅班次
- `GET /api/search?q=<站號或站名>`

只計巴士路線（GTFS route_type 3 / 700–799）。終點站唔會顯示落客嘅班次，過咗午夜嘅班次都計埋。
