# TEST.md

Smoke tests: **2 tests** total.

Build-time smoke specs run inside each Dockerfile `-test` stage. Specs live
under `test/bats/smoke/{shared,devel-test,runtime-test}/`; `shared/` runs on
every `-test` stage, the per-stage folders hold stage-specific assertions.
The figure above is the total `@test` count across all stage folders, kept
in sync with `grep -cE '^@test'` (base's `sync-doc-counts.sh` source of
truth) -- regenerate it when you add or remove specs.

## Smoke specs

### test/bats/smoke/shared/ros_node-rs_env.bats (2)

| Test | Description |
|------|-------------|
| `entrypoint.sh is installed and executable` | Entrypoint present + executable |
| `bash is available on PATH` | bash resolvable on PATH |

## 測試工具

### test/bats/unit/pose_probe.py

單元測試用它經由 topic 驅動 object_pose node（模擬排程器與上游）。

```sh
pose_probe.py <in topic> <out topic> <case> <count> <listen s> \
  --sched <scheduler node> --step <step> \
  [--id-prefix <p>] [--status-out <file>] [--command-step <step>] [--no-command]
```

- 先等（最多 30 秒）node 的資料訂閱與 `<scheduler node>/step_command` 訂閱都配對上。
- 接著以 10 Hz 送 `<count>` 個請求：每個請求先送 `StepCommand` ONCE（step 為 `<step>`，或 `--command-step` 指定的值；`--no-command` 時不送；`timeout_ms` 5000），再送同一 `request_id` 的 `<case>` 的 `ObjectGeometryArray`。`request_id` 為 `<id prefix>-<n>`，n 從 1 開始，預設前綴 `req`。
- `count` 為 0：只送一個請求 `<id prefix>-1`，每 0.5 秒重送一次它的 `ObjectGeometryArray`，直到收到第一則輸出。
- 最後一次發送後在 `<out topic>` 上收 `<listen s>` 秒（`count` 為 0 時收到第一則輸出且該請求有 DONE／FAILED，或逾時為止），每則 `ObjectPoseArray` 印成一行 JSON。
- `<scheduler node>/step_status` 收到的每則 `StepStatus` 以一行 JSON（`request_id`、`step`、`state`、`detail`、`duration_ms`）寫到 `--status-out`。
- 收完回傳 0；有訂閱一直沒配對上則回傳 2。

各 case（相機座標系、公尺；header 為 `<request_id>`、12 s 34 ns、frame `camera`）：

| case | 內容 | 用途 |
|---|---|---|
| `mixed` | cup#7：中心點 (0.1, 0.2, 1.0)、10×2 點、平面 (0, 0, -1, 1)；box#8：中心點 (0, 0, 1)、10×1 點、平面 NaN（未計算） | 部分項目被跳過 |
| `good` | 只有 cup#7 | 每項都成功 |
| `tilted` | tilt#1：中心點 (0, 0, 1)、10×1 點、平面 (0.6, 0, -0.8, 1) | 傾斜平面的方向 |
| `all_bad` | box#8 與 bag#9，平面皆為 NaN | 全部失敗 |
| `empty` | 沒有項目 | 空輸入 |
