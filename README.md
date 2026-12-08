# object_pose

應用層模組：由算法層輸出的 3D 幾何（相機座標系的中心點、擬合平面）算出物體姿態。

## 用途

- 輸入 `ObjectGeometryArray`：每個請求一則，每項含 `prompt_name`、`instance_id`、`ObjectGeometry`（中心點、擬合平面〔法向量〕，皆在相機座標系）。
- 輸出 `ObjectPoseArray`：每個請求一則，每項含 `prompt_name`、`instance_id`、`pose`、`normal`。
  - 位置＝輸入的中心點。
  - 方向由平面法向量推得（算法見〈參數〉）。
  - `normal`＝實際使用的單位法向量（正規化並套用 `orientation.normal_facing` 之後；相機 +Z 經 `pose` 的方向旋轉後即為 `normal`）。
  - 座標系維持相機座標系；**不轉換到機器人座標**，座標轉換由下游以 tf 處理（D28）。
- 物體資訊只來自輸入資料，程式內不寫死任何物件知識（D25）。

## 輸入輸出

node 名稱 `object_pose`（`ros2 run node_ros object_pose`，launch：`launch/object_pose.launch.xml`）。型別來自 `vision_interfaces` v0.1.0（見〈開發〉）。

| 方向 | port | topic（預設） | 型別 |
|---|---|---|---|
| 輸入 | `geometry` | `~/input/geometry` | `vision_interfaces/msg/ObjectGeometryArray` |
| 輸出 | `pose` | `~/output/pose` | `vision_interfaces/msg/ObjectPoseArray` |

- port 與型別宣告在 repo 根目錄的 `module.toml`（pipeline_scheduler 的模組契約），和參數檔的 `topics.input.geometry`、`topics.output.pose` 一致。
- topic 名稱與 QoS 是參數（`topics.<input|output>.<port>`、`qos.<input|output>.<port>.*`），預設值在參數檔：處理階段之間用的 reliable、volatile、keep_last、depth 10。

每個請求輸入一則 `ObjectGeometryArray`，每項 `ObjectGeometry` 對應到核心的一個項目：

| 核心欄位 | 來源 |
|---|---|
| `prompt_name`、`instance_id` | 原樣帶入 |
| 中心點 | `centroid` |
| 平面法向量 | `plane.coef[0..3]` |
| 平面距離 | `plane.coef[3]` |
| 點數 | `points.width * points.height` |

每個請求輸出**一則** `ObjectPoseArray`，`header`（RequestHeader）與輸入相同。每項 `ObjectPose`：

| 欄位 | 說明 |
|---|---|
| `prompt_name` | 原樣帶自輸入 |
| `instance_id` | 原樣帶自輸入（u32） |
| `pose` | 位置＝中心點；方向見〈計算步驟〉 |
| `normal` | 實際使用的單位法向量（正規化＋`normal_facing` 之後） |

- 輸出順序與輸入相同。
- 跳過失敗項：某項失敗只跳過該項，其他項照樣輸出（盡量輸出能算的部分，D38）。被跳過的項目（`prompt_name`、`instance_id`、錯誤）寫進 log（info）。
- 只有**全部項目都失敗**，或**沒有任何項目**（空輸入）時，整個請求才是 FAILED：不送任何訊息，並寫一則 warning log。
- 核心 `compute_pose_array` 回傳 `Result<PoseArrayOutput, ArrayError>`：
  - `Ok(PoseArrayOutput { poses, skipped })`：`poses` 為成功項（依輸入順序，各項等於該項的 `compute_pose` 結果）；`skipped` 為失敗項的 `SkippedItem`（`index`、`prompt_name`、`instance_id`、`error`，依輸入順序），可為空。
  - `Err(ArrayError::NoItems)`：空輸入。
  - `Err(ArrayError::AllFailed { skipped })`：全部失敗，`skipped` 含所有項目。

### 排程器接點

外層把每個請求的結果整理成 `StepReport`（`node_ros::step`）：`Succeeded { skipped }`（已輸出，`skipped` 為被跳過的項目）或 `Failed { reason }`（未輸出）。排程器整合套件（pipeline_scheduler#2 第二刀）尚未完成，目前 `StepReport` 只寫進 log；之後由整合套件轉成 StepStatus（被跳過的項目放在 `detail`，格式由外層決定）。

## 參數

| 參數 | 可選值 | 預設 |
|---|---|---|
| `orientation.method` | `normal_reference_x`｜`shortest_arc` | `normal_reference_x` |
| `orientation.normal_facing` | `toward_camera`｜`away_from_camera`｜`as_given` | `toward_camera` |
| `min_points` | 正整數 | `3` |

預設值只在參數檔 `config/object_pose.param.yaml`，並以 `schema/object_pose.schema.json` 驗證（D50）；程式內不寫預設值，核心的 `PoseConfig` 沒有 `Default`，缺少或不合法時 node 以非 0 結束並寫出參數名稱。

參數分層：repo 參數檔 < 部署參數檔（launch 參數 `deploy_param_file`）< `-p`。topic 與 QoS 參數見〈輸入輸出〉。

### 計算步驟

1. 法向量 `n` 先正規化。長度的計算先除以最大分量的絕對值 `m` 再平方（`|n| = m·|n/m|`），所以極大的有限分量不會溢位成 inf；長度判定見〈失敗〉。
2. `orientation.normal_facing`（相機在原點，`c` 為中心點）：
   - `toward_camera`：若 `n·c > 0` 則 `n ← -n`（讓 `n` 指向相機）。
   - `away_from_camera`：若 `n·c < 0` 則 `n ← -n`。
   - `as_given`：不改。
   - 中心點在原點（`n·c = 0`）時不翻轉。
3. `orientation.method`：
   - `normal_reference_x`：物體 z 軸＝`n`；物體 x 軸＝相機 +X 投影到垂直 `n` 的平面後正規化；若投影長度 < 1e-6（`n` 與 +X 平行），改用相機 +Y 投影；y 軸＝z × x。方向＝以 [x y z] 為行（column）的旋轉矩陣。
   - `shortest_arc`：把相機 +Z `(0,0,1)` 以最小角度轉到 `n` 的旋轉，`q = (+Z × n, 1 + n_z) = (-n_y, n_x, 0, w)`，再正規化：
     - `n_z ≥ 0`：`w = 1 + n_z`。
     - `n_z < 0`：`w = (n_x² + n_y²) / (1 − n_z)`（單位向量下與 `1 + n_z` 相等，但在 `n` 接近 −Z 時不會相減抵消）。
     - `n_x = n_y = 0` 且 `n_z < 0`（`n = −Z`）：取繞 +X 180°，即 `(x,y,z,w) = (1,0,0,0)`。
4. 輸出四元數 `(x,y,z,w)` 為單位長度，並正規化成 `w ≥ 0`（同樣先除以最大分量再算長度，避免下溢）。

## 限制

- **單一平面只決定法向量方向（2 個自由度）。** 繞法向量的旋轉（類似 yaw）無法由單一平面決定；輸出中這部分只是所選方法的慣例，**不具物理意義，下游不應解讀為物體朝向**。
- 因此 pose_compare 第一版只比較位置（xyz）。
- 各方法的奇異點：`shortest_arc` 在 `n` 接近 −Z（平面正對相機，配合 `toward_camera` 時最常見）時，法向量的微小雜訊會讓繞法向量的那部分大幅跳動；`normal_reference_x` 的奇異點在 `n` 接近 ±X（平面側對相機，本來就幾乎看不到）。這也是預設選 `normal_reference_x` 的理由。
- 之後若需要完整方向，要有額外特徵，例如第二個平面、主軸（PCA）或 3D 模型對位。

## 失敗

以下情況該項失敗（核心 `compute_pose` 回傳 `PoseError`；外層的回報方式依 pipeline_scheduler#2）。請求中失敗的項目會被跳過，只有全部項目失敗或沒有項目時整個請求才 FAILED（見〈輸入輸出〉）。單項的檢查順序如下：

| 情況 | `PoseError` |
|---|---|
| 點數 < `min_points` | `TooFewPoints { count, min }` |
| 法向量退化：任一分量非有限（NaN/inf），或長度 < 1e-9（長度依〈計算步驟〉1 計算；分量極大時長度可能是 inf，視為夠長、不算退化） | `DegenerateNormal` |
| 中心點任一分量非有限 | `NonFiniteCentroid` |

上游平面未計算時，`ObjectGeometry.plane` 各欄位皆為 NaN，落在「法向量退化」→ `DegenerateNormal` → 該項被跳過（若所有項目皆如此則整個請求 FAILED）。

## 開發

所有建置與測試都在 Docker 裡跑，host 只需要 Docker 和 just（結構照 ros_node-rs 範本：純 Rust 核心 crate `core/`〔`node_core`，不依賴 ROS〕＋ROS 外層 crate `ros/`〔`node_ros`，rclrs〕）。

| 指令 | 內容 |
|---|---|
| `just build` | 建 devel 映像，在容器裡 `cargo build` |
| `just test` | 建 devel-test 映像，跑 `test/bats/` 的 unit、repo、image 三組測試，含 `cargo test --workspace` |
| `just lint` | 在 devel 映像裡跑 `cargo fmt --check` 和 `cargo clippy`（警告視為錯誤） |
| `just docker run` | 進入 devel 容器的互動 shell（ROS 與介面套件已 source） |

介面套件 `vision_interfaces` 固定在 tag v0.1.0，寫在 `interfaces.repos`（vcstool 格式）。Dockerfile 的 `interfaces` stage 用 `vcs import` 取得原始碼並以 colcon 建置到 `/opt/interfaces_ws/install`（映像裡的 rosidl_generator_rs 產生 Rust 型別），devel 映像複製這棵 install tree；`just` 指令與容器的 entrypoint 都會 source 它，程式裡以 `use ros_env::vision_interfaces;` 使用。要換版本就改 `interfaces.repos` 的 `version`。

在 devel 容器裡用 colcon 建置與執行（建在 repo 外面的 workspace）：

```sh
mkdir -p ~/node_ws && cd ~/node_ws
colcon build --base-paths ~/work/<repo 在 WS_PATH 下的路徑> --packages-up-to node_ros
source install/setup.bash
ros2 launch node_ros object_pose.launch.xml
```

CI（`.github/workflows/main.yaml`）的 `gate` 跑 `just test`。

## 授權

見 [LICENSE](LICENSE)。
