# object_pose

應用層模組：由算法層輸出的 3D 幾何（相機座標系的中心點、擬合平面）算出物體姿態。

## 用途

- 輸入 `ObjectGeometry`：中心點、擬合平面（法向量），皆在相機座標系。
- 輸出 `ObjectPose`：
  - 位置＝輸入的中心點。
  - 方向由平面法向量推得（算法見〈參數〉）。
  - 座標系維持相機座標系；**不轉換到機器人座標**，座標轉換由下游以 tf 處理（D28）。
- 物體資訊只來自輸入資料，程式內不寫死任何物件知識（D25）。

## 輸入輸出

| 方向 | topic | 型別 | 備註 |
|---|---|---|---|
| 輸入 | `~/input/geometry` | `ObjectGeometry` | 預定，待範本（ros_node-rs#1）與 `module.toml` |
| 輸出 | `~/output/pose` | `ObjectPose` | 預定，待範本（ros_node-rs#1）與 `module.toml` |

## 參數

| 參數 | 可選值 | 預設 |
|---|---|---|
| `orientation.method` | `normal_reference_x`｜`shortest_arc` | `normal_reference_x` |
| `orientation.normal_facing` | `toward_camera`｜`away_from_camera`｜`as_given` | `toward_camera` |
| `min_points` | 正整數 | `3` |

預設值最終放在 `config/object_pose.param.yaml` 並以 schema 驗證（D50，範本落地後加入）；程式內不寫預設值，核心的 `PoseConfig` 沒有 `Default`。

### 計算步驟

1. 法向量 `n` 先正規化。
2. `orientation.normal_facing`（相機在原點，`c` 為中心點）：
   - `toward_camera`：若 `n·c > 0` 則 `n ← -n`（讓 `n` 指向相機）。
   - `away_from_camera`：若 `n·c < 0` 則 `n ← -n`。
   - `as_given`：不改。
   - 中心點在原點（`n·c = 0`）時不翻轉。
3. `orientation.method`：
   - `normal_reference_x`：物體 z 軸＝`n`；物體 x 軸＝相機 +X 投影到垂直 `n` 的平面後正規化；若投影長度 < 1e-6（`n` 與 +X 平行），改用相機 +Y 投影；y 軸＝z × x。方向＝以 [x y z] 為行（column）的旋轉矩陣。
   - `shortest_arc`：把相機 +Z `(0,0,1)` 以最小角度轉到 `n` 的旋轉；`n = -Z` 時取繞 +X 180°，即 `(x,y,z,w) = (1,0,0,0)`。
4. 輸出四元數 `(x,y,z,w)` 為單位長度，並正規化成 `w ≥ 0`。

## 限制

- **單一平面只決定法向量方向（2 個自由度）。** 繞法向量的旋轉（類似 yaw）無法由單一平面決定；輸出中這部分只是所選方法的慣例，**不具物理意義，下游不應解讀為物體朝向**。
- 因此 pose_compare 第一版只比較位置（xyz）。
- 之後若需要完整方向，要有額外特徵，例如第二個平面、主軸（PCA）或 3D 模型對位。

## 失敗

以下情況回報 FAILED（核心 `compute_pose` 回傳 `PoseError`；外層的回報方式依 pipeline_scheduler#2）。檢查順序如下：

| 情況 | `PoseError` |
|---|---|
| 點數 < `min_points` | `TooFewPoints { count, min }` |
| 法向量退化：任一分量非有限（NaN/inf）或長度 < 1e-9 | `DegenerateNormal` |
| 中心點任一分量非有限 | `NonFiniteCentroid` |

## 開發

```sh
source ~/vision_ws/env.sh
just test   # 在 Docker（rust:1-bookworm）內跑核心單元測試，不需 ROS
just lint   # fmt + clippy
```

目前結構是暫時版：只有純 Rust 核心 crate `core/`（`object_pose_core`，不依賴 ROS）。ROS 外層、`module.toml`、參數檔等 ros_node-rs#1 範本落地後再加。

## 授權

見 [LICENSE](LICENSE)。
