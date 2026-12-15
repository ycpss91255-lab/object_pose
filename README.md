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
- 由 pipeline_scheduler（v0.2.0-rc2）指揮：每個請求在收到排程器的 `StepCommand` ONCE、且配對到該請求的輸入後才計算並輸出，結果以 `StepStatus` 回報（見〈排程器〉）。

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
- 只有**全部項目都失敗**，或**沒有任何項目**（空輸入）時，整個請求才是 FAILED：不送任何訊息，並寫一則 warning log（列出每個失敗項目）。
- 只在排程器的 `StepCommand` ONCE 配對到輸入時才輸出；沒有對應指令的輸入不會輸出（見〈排程器〉）。
- 核心 `compute_pose_array` 回傳 `Result<PoseArrayOutput, ArrayError>`：
  - `Ok(PoseArrayOutput { poses, skipped })`：`poses` 為成功項（依輸入順序，各項等於該項的 `compute_pose` 結果）；`skipped` 為失敗項的 `SkippedItem`（`index`、`prompt_name`、`instance_id`、`error`，依輸入順序），可為空。
  - `Err(ArrayError::NoItems)`：空輸入。
  - `Err(ArrayError::AllFailed { skipped })`：全部失敗，`skipped` 含所有項目。

### 排程器

node 用 pipeline_scheduler v0.2.0-rc2 的整合套件 `pipeline_scheduler_step`（Cargo git 依賴，tag v0.2.0-rc2；契約見 pipeline_scheduler 的 `doc/contract.md` 第 5 章）。

- 訂閱 `<scheduler.node>/step_command`、`<scheduler.node>/wiring`，發布 `<scheduler.node>/step_status`（型別來自 `pipeline_scheduler_msgs`）。`step` 不等於 `scheduler.step` 的指令忽略。
- 輸入 port `geometry` 以 `header.request_id` 配對（`paired_input`）；輸出 port `pose` 由套件建立，接線公告（`Wiring`）可改它們的 topic（`scheduler.wiring.enabled`）。
- `ONCE`：套件收到即回報 `STARTED`；該請求的 `ObjectGeometryArray` 到齊後（先到或後到都可，最多保留 `scheduler.input_buffer` 個 request_id）node 算一次並結束該請求：

| 結果 | 輸出 | `StepStatus` |
|---|---|---|
| 每項都算出姿態且無標記 | `ObjectPoseArray` | `DONE`，detail 空 |
| 有接近奇異點的項目且無跳過項目 | `ObjectPoseArray`（全部項目） | `DONE`，detail 逐項列出 `NearSingular` 標記 |
| 部分項目被跳過 | `ObjectPoseArray`（成功項） | `DONE`，detail `skipped: ` 加每個被跳過項目的 `prompt_name`、`instance_id`、錯誤 |
| 全部失敗 | 不輸出 | `FAILED`，detail `all <n> items failed: ` 加每個失敗項目 |
| 沒有項目 | 不輸出 | `FAILED`，detail `no items` |
| 發布失敗 | — | `FAILED`，detail `output 'pose': publish failed: …` |

接近奇異點的項目照常發布，即使全部項目都接近奇異點也回報 `DONE`。每個標記的格式為 `NearSingular prompt_name=… instance_id=… angle_deg=… min_singular_angle_deg=…`。若同一請求也有跳過的項目，detail 保留原本的 `skipped: …`，再附上標記。節點將同一請求的所有標記合併成一筆 WARN，沿用一秒節流。節流不影響各請求的 detail。

- 輸入在 `StepCommand.timeout_ms` 內沒到：套件回報 `FAILED`（`input 'geometry' for request <id> did not arrive`），不計算。
- `CONTINUOUS`：node 不做持續處理（未註冊 `on_continuous`），套件照樣回報 `STARTED`／`DONE`。
- 沒有排程器指令時 node 不輸出任何訊息。

外層把每個請求的結果整理成 `StepReport`（`node_ros::step`），再由 `step_outcome` 轉成上表的 `StepOutcome`（`Done`／`DoneWith`／`Failed`）。

## 參數

| 參數 | 可選值 | 預設 |
|---|---|---|
| `orientation.method` | `normal_reference_x`｜`shortest_arc` | `normal_reference_x` |
| `orientation.normal_facing` | `toward_camera`｜`away_from_camera`｜`as_given` | `toward_camera` |
| `orientation.min_singular_angle_deg` | 有限浮點數，0～90°，0 停用。定向後與奇異方向的夾角小於此值時標記並照常輸出，等於門檻時不標記 | `12.0` |
| `min_points` | 正整數 | `3` |
| `scheduler.step` | 排程器 config 的 `[[step]].name` | `object_pose` |
| `scheduler.node` | 排程器 node 的絕對名稱（不以 `/` 結尾） | `/vision/pipeline_scheduler` |
| `scheduler.wiring.enabled` | `true`｜`false`（是否套用接線公告） | `true` |
| `scheduler.input_buffer` | 正整數（每個配對輸入 port 保留的 request_id 數） | `8` |

部署時通常以部署參數檔設定 `scheduler.step`、`scheduler.node`。預設值只在參數檔 `config/object_pose.param.yaml`，並以 `schema/object_pose.schema.json` 驗證（D50）；程式內不寫預設值，核心的 `PoseConfig` 沒有 `Default`，缺少或不合法時 node 以非 0 結束並寫出參數名稱（`scheduler.*` 由 `StepNode::new` 檢查）。

數值欄位預設接受 `.nan`、`.inf`、`-.inf`；schema 欄位標註 `"format": "finite"` 時，參數檔該欄位為 NaN 或 ±inf 會驗證失敗並寫出欄位名稱。目前本 repo 的 schema 沒有浮點欄位，所以沒有標註。

參數分層：repo 參數檔 < 部署參數檔（launch 參數 `deploy_param_file`）< `-p`。topic 與 QoS 參數見〈輸入輸出〉。

### 計算步驟

1. 法向量 `n` 先正規化。長度的計算先除以最大分量的絕對值 `m` 再平方（`|n| = m·|n/m|`），所以極大的有限分量不會溢位成 inf；長度判定見〈失敗〉。
2. `orientation.normal_facing`（相機在原點，`c` 為中心點）：
   - `toward_camera`：若 `n·c > 0` 則 `n ← -n`（讓 `n` 指向相機）。
   - `away_from_camera`：若 `n·c < 0` 則 `n ← -n`。
   - `as_given`：不改。
   - 中心點在原點（`n·c = 0`）時不翻轉。
3. 量出定向後法向量與最近奇異方向的夾角（`normal_reference_x` 取 ±X，`shortest_arc` 取 −Z）。小於 `orientation.min_singular_angle_deg` 時，核心在 `Pose.near_singular_angle_deg` 保留該角度。無論是否標記，都依 `orientation.method` 計算方向。
   - `normal_reference_x`：物體 z 軸＝`n`；物體 x 軸＝相機 +X 投影到垂直 `n` 的平面後正規化；若投影長度 < 1e-6（`n` 與 +X 平行），改用相機 +Y 投影；y 軸＝z × x。方向＝以 [x y z] 為行（column）的旋轉矩陣。
   - `shortest_arc`：把相機 +Z `(0,0,1)` 以最小角度轉到 `n` 的旋轉，`q = (+Z × n, 1 + n_z) = (-n_y, n_x, 0, w)`，再正規化：
     - `n_z ≥ 0`：`w = 1 + n_z`。
     - `n_z < 0`：`w = (n_x² + n_y²) / (1 − n_z)`（單位向量下與 `1 + n_z` 相等，但在 `n` 接近 −Z 時不會相減抵消）。
     - `n_x = n_y = 0` 且 `n_z < 0`（`n = −Z`）：取繞 +X 180°，即 `(x,y,z,w) = (1,0,0,0)`。
4. 輸出四元數 `(x,y,z,w)` 為單位長度，並正規化成 `w ≥ 0`（同樣先除以最大分量再算長度，避免下溢）。

## 適用範圍

執行 `just scope` 在 devel 容器內以合成資料呼叫 `compute_pose`。表中邊界只涵蓋列出的取樣點，未測上游平面擬合品質。傾角 θ 從 −Z 朝 +X 和 −X 量起，兩側分別計算均方根誤差（RMS），取較大值。雜訊掃描固定朝 +X。

每個角度與雜訊組合以種子 42 產生 4096 次擾動，在法向量切平面的兩個正交方向各加標準差 σ 的獨立高斯角擾動，沿球面旋轉。量測時使用 `as_given` 並停用門檻，避免翻面與篩選影響統計。以無雜訊姿態為基準，量法向量夾角、相對四元數繞局部 Z 的扭轉角，以及完整旋轉角。

| 條件 | 掃描範圍 | 判定準則 | 實測邊界 | 範圍外行為 | 重跑指令 |
|---|---|---|---|---|---|
| 傾角 θ（`normal_reference_x`） | 0～90°，朝 ±X，σ＝0.5° | 法向量 RMS ≤1°、繞法向量 RMS ≤5° | 誤差合格 0～84°，預設未標記 0～78° | 與奇異方向夾角 <12° 照樣輸出並標記 `NearSingular`，下游不得依賴繞法向量的旋轉 | `just scope` |
| 法向量雜訊（`normal_reference_x`） | θ＝45°，σ＝0～10°，間隔 1° | 姿態 RMS ≤5° | σ ≤2° 合格，3° 起超標 | 輸入無 σ，僅依單筆幾何檢查 | `just scope` |
| 傾角 θ（`shortest_arc`） | 0～90°，朝 ±X，σ＝0.5° | 法向量 RMS ≤1°、繞法向量 RMS ≤5° | 誤差合格 12～90°，預設未標記 12～90° | 與奇異方向夾角 <12° 照樣輸出並標記 `NearSingular`，下游不得依賴繞法向量的旋轉 | `just scope` |
| 法向量雜訊（`shortest_arc`） | θ＝45°，σ＝0～10°，間隔 1° | 姿態 RMS ≤5° | σ ≤1° 合格，2° 起超標 | 輸入無 σ，僅依單筆幾何檢查 | `just scope` |
| 點數 | 0～4 | ≥ `min_points` | 3～4 通過 | 低於 3 回報 `TooFewPoints` | `just scope` |
| 法向量長度 | 1e-12～1e-6（十倍取樣）、NaN、±inf | 分量有限且長度 ≥1e-9 | 1e-9～1e-6 通過 | 過短或非有限回報 `DegenerateNormal` | `just scope` |
| 非有限中心點 | z＝NaN、±inf | 一律拒絕 | 3/3 拒絕 | `NonFiniteCentroid` | `just scope` |
| 中心點距離 | z＝1e-3～1e6（十倍取樣）、1e-200、1e200 | 位置相等、單位法向量翻轉正確、四元數長度誤差 <1e-12 | 12/12 通過 | 無有限距離上限檢查，非有限回報 `NonFiniteCentroid` | `just scope` |

σ＝0.5° 時法向量 RMS 約 0.708°，採 1° 作為方向誤差上限。扭轉與完整姿態採 5° 作為比較兩種方法的誤差預算。距離奇異方向 6° 時 `normal_reference_x` 已達標，`shortest_arc` 則要到 12°。共用預設值取較保守的 12°，因此前者部分誤差合格的角度也會被標記。使用 `shortest_arc` 時，正對相機的平面會照樣輸出並標記。

輸出的角度與雜訊列以 PASS／FAIL 表示誤差是否達標。傾角列另以未加雜訊的法向量套用預設門檻，列出 OK 或 `NearSingular`。節點只看單筆輸入，無法由一個法向量推算 σ。最後的 `SCOPE PASS` 表示預設門檻標記所有傾角超標取樣點並保留姿態，且各項輸入檢查符合預期。

## 限制

- **單一平面只決定法向量方向（2 個自由度）。** 單靠平面無法決定繞法向量的旋轉。這個角度取決於所選方法的慣例，在任何情況下都不保證有意義，接近奇異點時更不可信。**下游不得依賴這個自由度來判斷物體朝向，即使沒有標記也一樣。**
- 因此 pose_compare 第一版只比較位置（xyz）。
- 各方法的奇異點：`shortest_arc` 在 `n` 接近 −Z（平面正對相機，配合 `toward_camera` 時最常見）時，法向量的微小雜訊會讓繞法向量的那部分大幅跳動；`normal_reference_x` 的奇異點在 `n` 接近 ±X（平面側對相機，本來就幾乎看不到）。這也是預設選 `normal_reference_x` 的理由。
- 之後若需要完整方向，要有額外特徵，例如第二個平面、主軸（PCA）或 3D 模型對位。

## 失敗

以下情況該項失敗（核心 `compute_pose` 回傳 `PoseError`；外層的回報見〈排程器〉）。請求中失敗的項目會被跳過，只有全部項目失敗或沒有項目時整個請求才 FAILED（見〈輸入輸出〉）。單項的檢查順序如下：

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

介面套件寫在 Dockerfile 旁的兩個檔案：`interfaces.repos`（vcstool 格式，`version` 必須是遠端的 tag），各自固定 tag：`vision_interfaces` v0.1.0、`pipeline_scheduler_msgs` v0.2.0-rc2（pipeline_scheduler repo）；`interfaces.packages` 一行一個要建置的套件（`vision_interfaces`、`pipeline_scheduler_msgs`），只建置列出的套件與其依賴。rust-base stage 內建範本的 `interfaces-build`（`script/interfaces-build.sh`），devel stage 用它 `vcs import` 並以 colcon 建置到 `/opt/interfaces/install`（映像裡的 rosidl_generator_rs 產生 Rust 型別）；`just` 指令、測試與容器的 entrypoint 都會 source 它，程式裡以 `use ros_env::vision_interfaces;` 使用。要換版本就改 `interfaces.repos` 的 `version`（`pipeline_scheduler_msgs` 要和 `Cargo.toml` 的 `pipeline_scheduler_step` tag 一致）。

Cargo 依賴（含 git 依賴 `pipeline_scheduler_step`）由 devel 映像預先 `cargo fetch`，`just test` 離線執行；改了依賴要先在有網路的容器裡更新 `Cargo.lock`。

在 devel 容器裡用 colcon 建置與執行（建在 repo 外面的 workspace）：

```sh
mkdir -p ~/node_ws && cd ~/node_ws
colcon build --base-paths ~/work/<repo 在 WS_PATH 下的路徑> --packages-up-to node_ros
source install/setup.bash
ros2 launch node_ros object_pose.launch.xml
```

CI（`.github/workflows/main.yaml`）的 `gate` 跑 `just test`。

`just test` 的測試容器（compose 的 `test` 服務）使用 private IPC：`setup.toml` 的 `["stage:devel-test"]` 設 `"network.ipc" = "private"`。測試裡的 ROS 節點用 Fast DDS 共享記憶體傳輸，在 host IPC 下會把 `fastrtps_*` 檔寫進主機 `/dev/shm`，節點異常結束就留下並累積，也會經共享記憶體和主機或其他容器的 DDS 參與者互通。private IPC 讓這些檔案留在容器自己的 `/dev/shm`，容器移除時一起清掉，容器內節點之間仍走共享記憶體。`/dev/shm` 大小是 Docker 預設 64 MB，可用 `[resources] shm_size` 調整（只對非 host IPC 的服務生效）。devel 服務（`just docker run`）維持 `[network]` 的 `ipc = "host"`，執行期預設不變。

### `just e2e`

在 repo 根目錄執行：

```sh
just e2e
```

指令會建置 Docker 測試映像，在使用 bridge 網路、private IPC 與 `ROS_DOMAIN_ID=230` 的容器內用 colcon 建置節點，再透過 `object_pose.launch.xml` 載入 `config/object_pose.param.yaml`。腳本等到通訊端點就緒後，扮演排程器送出一次 `ONCE` 的 `StepCommand`，並送出由 `example/input.yaml` 建立、具有相同 `request_id` 的 `ObjectGeometryArray`。

`cup` 的平面有效，`output/pose` 應只回傳它的姿態。`box` 的平面係數為 NaN，節點應在 `StepStatus.detail` 說明跳過原因。腳本依 `example/expected.yaml` 逐項比對，位置、法向量與四元數各分量的絕對容差為 `1e-6`；四元數欄位 `orientation_xyzw` 依 x、y、z、w 排列，所以 `[1.0, 0.0, 0.0, 0.0]` 是繞 x 軸轉 180 度，不是單位四元數，其餘欄位須完全相符。可用 `E2E_EXPECTED` 指定另一份預期檔。比對不符時，該欄會標記 `NG`，最後印出 `E2E FAIL` 並以非零結束碼退出。

成功時結束碼為 0，完整輸出如下。

```text
objects.count actual=1 expected=1 tolerance=exact OK
objects[0].prompt_name actual=cup expected=cup tolerance=exact OK
objects[0].instance_id actual=7 expected=7 tolerance=exact OK
objects[0].position actual=[0.1, 0.2, 1.0] expected=[0.1, 0.2, 1.0] tolerance=1e-06 OK
objects[0].normal actual=[0.0, 0.0, -1.0] expected=[0.0, 0.0, -1.0] tolerance=1e-06 OK
objects[0].orientation_xyzw actual=[1.0, 0.0, 0.0, 0.0] expected=[1.0, 0.0, 0.0, 0.0] tolerance=1e-06 OK
StepStatus.status actual=DONE expected=DONE tolerance=exact OK
StepStatus.detail actual=skipped: prompt_name=box instance_id=8 (DegenerateNormal) expected=skipped: prompt_name=box instance_id=8 (DegenerateNormal) tolerance=exact OK
E2E PASS
```

### 結束與容器啟動

- rclrs 不裝 signal handler，由 `node_ros::shutdown` 處理：安裝 handler 後，SIGINT 或 SIGTERM 會讓執行中的 `spin` 結束。若訊號在第一次 `spin` 開始前或兩次 `spin` 之間到達，下一次 `spin` 會立即回傳。handler 會繼續接收後續訊號，node 正常退出時會刪掉就緒檔。node 卡住時用 SIGKILL 終止。
- `script/entrypoint.sh` 不是容器的 entrypoint，而是被 base 的 entrypoint source 進來的：裡面不能 `exec`（最後的 `exec "$@"` 由 base 負責），也不 source base 的 logging／watchdog。它依序載入 ROS、介面套件與應用程式的 `setup.bash`（後兩者存在時才載入），前後用 `set +u`／`set -u` 包住，因為 ROS 的 setup.bash 會讀未定義變數，而 base 以 `set -u` 執行。

### runtime 映像

`builder` 以 release 模式建置 `node_ros`。`runtime` 從 `ros:humble-ros-core` 開始，複製 `/opt/app/install` 和 `/opt/interfaces/install`，包含 `object_pose`、`node_ready`、啟動檔、參數檔，以及 `vision_interfaces` 和 `pipeline_scheduler_msgs`。映像不含 Rust 工具鏈或本專案的原始碼。以映像測試建出的 `object_pose-spec:runtime` 為例，可直接使用安裝好的啟動檔。

```sh
docker run --rm object_pose-spec:runtime ros2 launch node_ros object_pose.launch.xml
```

CI 的 build-worker 會依 Dockerfile 建置 `runtime` 與 `runtime-test`。後者在前者上執行煙霧測試，分別用 `ros2 run` 和 `ros2 launch` 啟動節點並確認就緒。下列檢查失敗時會中止建置並列出缺項。

- `ros-env` 編入的每個介面套件都要有 `lib<pkg>__rosidl_typesupport_c.so`。若基底映像缺少由 apt 提供的套件，請在 `runtime` 的 `apt-get install` 補上 `ros-${ROS_DISTRO}-<pkg>`，並將套件名中的底線換成連字號。
- `lib/node_ros/` 下至少要有一個 ELF 執行檔。測試用 `ldd` 逐一檢查執行檔需要的共享函式庫和符號版本，略過腳本。

### 建置設定

- `setup.toml` 的第一條映像名稱規則是 `@basename`：本機映像與 compose project 名稱取自 repo 根目錄的目錄名。主 checkout 是 `object_pose`；git worktree 目錄 `object_pose-<suffix>` 得到自己的 `object_pose-<suffix>`，平行跑測試不會互相覆蓋。CI 與發布的映像名稱由 `.github/workflows/main.yaml` 的 `image_name`、`archive_name_prefix` 決定，不受目錄名影響。
- `BASE_IMAGE`（ROS 2 Humble）寫在 `setup.toml`，不寫成 Dockerfile 的 ARG 預設值，這樣 `just base upgrade` 更新範本擁有的 Dockerfile 時不會蓋掉它。
- `ros/Cargo.toml` 的 `install_to_share` 安裝 `ros/share/config`，不安裝整個 `config/`，因為 `config/` 還放著 base 的元件目錄。`ros/share/config/` 為每個 `config/*.param.yaml` 放一個 symlink（複製時會跟隨），少了某個 symlink 時 `test/bats/unit/07_param_layers_qos.bats` 會失敗。

### CI

- base 的 build-worker 不讀 `setup.toml`，所以 `main.yaml` 另外傳 `BASE_IMAGE=ros:humble-ros-base` 和 `RUNTIME_IMAGE=ros:humble-ros-core`。建置與執行必須使用相同的 ROS 發行版。升級時請同步修改 `setup.toml` 的 `[[build.args]]` 與 `.github/workflows/main.yaml` 的 `build_args`。
- `merge_group_same_repo` 為 `true`：merge queue 的 payload 不帶 head repo，build-worker 的 fork 防護預設會跳過建置；只有 maintainer 能把 PR 放進 merge queue，所以佇列中的 group 視為可信。
- `merge-group-trust` job 目前直接輸出 `true`；等 base#2592 在 `.base/dist/` 提供 `merge_group_trust.sh` 後，改用它做檢查（build-worker 的呼叫經 `needs` 讀結果，不用改）。
- `call-release`（只在 tag 上執行）在 job 上自帶 `permissions: contents: write`，因為它用 `softprops/action-gh-release` 建 GitHub Release；被呼叫的 workflow 只能縮小呼叫端給的權限、不能放大，預設的 `GITHUB_TOKEN` 又是唯讀。權限放在這個 job 而不是 workflow 層級，`call-docker-build` 才不會繼承用不到的寫入權。
- `gate` 是唯一的必要檢查，用 `if: always()`：建置失敗或取消時 `gate` 會失敗，而不是被跳過（被跳過的必要檢查會被當成通過）。

## 授權

見 [LICENSE](LICENSE)。
