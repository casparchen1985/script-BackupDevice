# Backup Device (RK96)

Cipherlab (RK96) 硬體識別欄位的備份／回寫工具。  
透過 `adb shell hwver get/set` 在裝置與 `<SN>-YYMMDD_HHmmss.xml` 之間做雙向同步，並在每次操作後自動驗證。

## 功能

| 動作 | 說明 |
| --- | --- |
| `export` | 從連線中的裝置讀取設定的欄位，輸出 `<SN>-YYMMDD_HHmmss.xml` |
| `import <xml>` | 讀取 XML，將欄位回寫至裝置（會先比對 SN，必要時用 `-Force` 跳過） |
| `verify <xml>` | 比對 XML 與裝置目前值，純讀取不寫入 |
| `show` | 讀取裝置欄位並列印到 console，不產生 XML、不寫入裝置 |

`export` / `import` 完成後會重新讀取裝置並與 XML 逐欄位比對；`verify` 本身就是比對。

## 需求

- Windows 10 / 11，CMD 或 PowerShell 5.1 以上
- Android SDK Platform-Tools（`adb` 須在 PATH 中）
- 目標裝置必須是 **userdebug** 或 **eng** build（否則 `adb root` 會被拒絕，腳本會在檢查階段直接離開）
- USB 偵錯已授權

## 檔案結構

```
backup_device_RK96/
├── backup_device.bat       # CMD/PowerShell 共用入口
├── backup_device.ps1       # 主邏輯
├── device_fields.conf      # 欄位設定
├── exported_xml/           # export 輸出的 XML（自動建立、被 .gitignore 排除）
├── logs/                   # 執行 log（自動建立、被 .gitignore 排除）
├── .gitignore
└── README.md
```

## 使用方式

CMD 或 PowerShell 任一皆可：

```bat
:: 備份目前裝置 → 自動輸出 exported_xml/<SN>-YYMMDD_HHmmss.xml
:: 例：exported_xml/PCT1234567-260521_153045.xml
backup_device.bat export

:: 指定輸出檔（路徑會照搬；父資料夾若不存在會自動建立）
backup_device.bat export -XmlPath D:\backups\unit01.xml

:: 從 XML 回寫至裝置（會先比對裝置 SN 與 XML 內 sn 屬性）
backup_device.bat import exported_xml\PCT1234567-260521_153045.xml

:: SN 不一致時，必須加 -Force 才會繼續寫入
backup_device.bat import other_unit.xml -Force

:: 不寫入，只比對 XML 與裝置
backup_device.bat verify exported_xml\PCT1234567-260521_153045.xml

:: 只查詢、不產生 XML、不寫入
backup_device.bat show

:: 多裝置時指定 adb serial
backup_device.bat export -DeviceSerial 1234567890ABCDEF

:: 使用其他設定檔
backup_device.bat export -ConfigFile custom_fields.conf
```

- 未指定 `-DeviceSerial` 且連接多台 *authorized* 裝置時，腳本會列出清單請使用者輸入編號
- 若有 `unauthorized` / `offline` / `recovery` 等非 authorized 狀態的裝置存在，會以 `[WARN]` 列出，協助判斷為何裝置沒被偵測到

### 從 PowerShell 呼叫（推薦）

若主要從 PowerShell 使用，直接跑 `.ps1` 可以完全跳過 cmd shell，輸出最乾淨：

```powershell
# 直接呼叫
.\backup_device.ps1 show

# 若執行原則受限，明確 bypass
powershell -ExecutionPolicy Bypass -File .\backup_device.ps1 export
```

> **AutoRun noise 警告**：在某些機器上，CMD 啟動時會執行 `HKCU\Software\Microsoft\Command Processor\AutoRun`。若該值被誤設為 PowerShell 語法（例如 `[Console]::OutputEncoding = ...`），CMD 跑 `.bat` 之前會印一行錯誤到 stderr。這個訊息**無法從 .bat 內部抑制**（AutoRun 比腳本內容更早執行）。  
> 解法：1) 修正 / 清空該 registry 值；或 2) 直接用上述 PowerShell 用法繞過 cmd。  
> 注意：本工具的 exit code 不會受此影響（`.bat` 使用 `endlocal & exit %RC%` 顯式重設 errorlevel）。

## 欄位設定（device_fields.conf）

每行一個欄位名稱，`#` 開頭為註解。預設讀寫指令：

```
read:  adb shell hwver get <field>
write: adb shell hwver set <field> <value>
```

預設欄位：

```
sn
pcbsn
wifimac
btmac
keytype
imei1
imei2
```

### 自訂讀寫指令

可用 pipe 分隔覆寫單一欄位：

```
<field_name> | <shell read cmd> | <shell write cmd with {value} placeholder>
```

範例：

```
model    | getprop ro.product.model    | echo readonly
buildver | getprop ro.build.display.id | echo readonly
```

- 讀／寫指令是 device 上的 shell 命令（不含 `adb shell` 前綴）
- `{value}` 會在寫入時被替換為 XML 中的值；值已自動加引號並 escape 雙引號
- 只給一個 pipe 時（`name | read`），寫入指令會 fallback 到預設

## XML 格式

```xml
<?xml version="1.0" encoding="UTF-8"?>
<device_info sn="PCT1234567" adb_serial="ABCDEF" exported_at="2026-05-21 15:30:45">
  <fields>
    <sn status="ok">PCT1234567</sn>
    <pcbsn status="ok">PCB-998877</pcbsn>
    <wifimac status="ok">AA:BB:CC:DD:EE:FF</wifimac>
    <btmac status="ok">AA:BB:CC:DD:EE:01</btmac>
    <keytype status="ok">QWERTY</keytype>
    <imei1 status="ok">350000000000001</imei1>
    <imei2 status="empty"></imei2>
  </fields>
  <warnings>
    <warning>imei2: empty</warning>
  </warnings>
</device_info>
```

欄位 `status` 屬性：

| 值 | 意義 | Import 行為 | Verify 行為 |
| --- | --- | --- | --- |
| `ok` | 正常讀取到非空值 | 寫入 | 裝置必須也是 `ok` 且值相同才算 match |
| `empty` | 讀取成功但內容為空 | 跳過 | 裝置也讀到空 → match；有值 → mismatch；error → skip |
| `error` | 讀取失敗（含 `error` 屬性記錄原因） | 跳過 | 一律 skip（XML 沒有可比對的值）|

> Verify 對 `status` 的處理在 v2 之前不一致，會把 `status="empty"` 的欄位誤判 mismatch。`export` 收尾 verify、`import` 收尾 verify、`verify` 三條路徑現已共用 `Compare-XmlField`。

### XML 多餘欄位

`import` / `verify` 只會處理 config 中列出的欄位。若 XML 還有 config 沒列的欄位，會在開頭以 `[WARN]` 列出被忽略的欄位名，避免靜默丟資料。

## 執行 Log

每次執行都會在 `logs/` 下建立獨立的 log：

```
logs/<SN>-<action>-MMDD_HHmmss.txt   # action = export | import | verify
```

- SN 未讀到時暫用 `PENDING`，讀到後 rename（timestamp 保持不變）
- 所有 `[INFO]/[OK]/[WARN]/[FAIL]` 同步寫入畫面與 log
- 開頭含 metadata（Action、XmlPath、Config、Started）
- 結尾含 Finished 時間與 ExitCode
- 即使早期錯誤離開（如 build type 不符），log 仍會落地

## Exit Code

| Code | 意義 |
| --- | --- |
| `0` | 全部成功，XML ↔ device 驗證通過 |
| `1` | 完成但有警告或欄位不匹配 |
| `2` | `adb` 不在 PATH |
| `3` | 裝置未連線、未授權、或選擇錯誤 |
| `4` | 設定檔不存在或無有效欄位 |
| `5` | XML 不存在或解析失敗 |
| `6` | 裝置非 userdebug/eng build |
| `7` | 安全檢查失敗（目前僅 import 時裝置 SN ≠ XML sn；需加 `-Force` 才能跳過） |

## Edge Case 處理

- **讀不到值**：標記 `status="empty"`，import 時自動 skip
- **讀取錯誤**（stderr 非空、stdout 含 `error|permission denied|not supported`、exit code 非 0）：標記 `status="error"` 並附 `error="..."` 屬性
- **裝置非 userdebug**：顯示 `ro.build.type` 後直接 `exit 6`
- **adb root 被拒**：顯示警告後續行，由 hwver 自行回報權限
- **多裝置連接**：列表請使用者選擇
- **非 authorized 狀態裝置**（unauthorized / offline / recovery / sideload / bootloader 等）：以 `[WARN]` 列出但不納入選擇清單
- **XML 缺欄位 / 欄位值空**：跳過該欄位並警告
- **XML 有 config 以外的欄位**：開頭 `[WARN]` 列出，避免靜默丟資料
- **裝置 SN ≠ XML sn**（import）：預設 `exit 7` 拒絕寫入，加 `-Force` 才繼續
- **寫入失敗**：log 中標記，繼續處理下一欄位，最終 verify 會偵測差異
- **SN 含特殊字元**：filename 中將 `\/:*?"<>|` 替換為 `_`
- **`-XmlPath` 父資料夾不存在**（export）：自動 `mkdir`

## 安全提醒

- 匯出的 XML 內含每台機器獨一無二的硬體識別資訊（SN、PCB SN、MAC、IMEI 等），屬機敏資料
- `.gitignore` 已排除 root 的 `*.xml` 及 `logs/`，避免誤入 repo
- 回寫前請務必確認 XML 對應的是該台裝置；本工具不會阻擋將 A 機 XML 寫到 B 機
