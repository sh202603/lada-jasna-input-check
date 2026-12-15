#Requires -Version 5.1
# Check-VideoInput.ps1 — lada-ex / jasna / kukkiri 入力ファイル事前チェッカー
#
# lada-ex / jasna / kukkiri に投入する前に、入力動画が各ツールの仕様に合っているか、
# PTS などの壊れが無いかを ffprobe/ffmpeg で検査する。問題があれば
# 原因と具体的な修復コマンド (コピペ実行可能) を提示する。
#
# Windows PowerShell 5.1 / PowerShell 7+ 両対応。
# ※ このファイルは UTF-8 (BOM 付き) で保存すること (BOM が無いと 5.1 が CP932 として誤読し日本語が壊れる)
#
# 使い方:
#   .\Check-VideoInput.ps1 <ファイル|フォルダ>
#   .\Check-VideoInput.ps1 D:\videos -Recurse -Target jasna -Level full
#   .\Check-VideoInput.ps1 D:\videos -Lang en        (英語で表示。既定は OS のカルチャで自動判別)
#   .\Check-VideoInput.ps1 D:\videos -LogFile log.txt (検査結果を 1 ファイルに保存。auto なら動画ごとに保存)
#   Check-VideoInput.bat <ファイル|フォルダ>   (cmd から。pwsh → powershell.exe の順で自動選択)
#
# チェックレベル:
#   quick    : ffprobe メタデータ + 先頭パケットのみ (数秒)
#   standard : quick + 全パケット PTS/DTS スキャン (既定。数GB で数十秒)
#   full     : standard + 全フレームデコード検証 (最も確実。実時間の数分の一)
#
# 表示言語 (-Lang):
#   auto (既定) : OS のカルチャが ja なら日本語、それ以外は英語
#   ja          : 日本語
#   en          : 英語
#
# 終了コード: 0=全て OK / 1=WARN あり / 2=FAIL あり
#
# 判定根拠 (各ツール main ブランチのソース調査による):
#   lada-ex : lada/utils/video_utils.py + lada/cli/utils.py (0.12.1-dev) — first_pts<0 や
#             time_base=1/10000000 で TorchCodec→PyAV フォールバック (低速化)。PyAV リーダーは
#             PTS<0 のフレームを捨てる。first_pts<-1000 で QSV クラッシュ回避。NVDEC 対象外の
#             コーデックは CPU デコード。ヘッダ FPS と実測 FPS の不一致は実測値で上書き。
#             フォルダ走査は mimetypes の video/* 判定 (単一ファイル指定は拡張子を見ない)
#   jasna   : 0.8.1 でメディア層が python_vali/PyNvVideoCodec から PyAV に全面移行し、
#             入力制約が大きく変わったため -JasnaVersion で判定基準を切り替える。
#     0.7.2 : NVDEC 必須でフォールバックが無く、h264/hevc/vp9/av1 以外は処理不能。
#             負の PTS のフレームはデコード時に黙って捨てられる
#     0.8.1 : CPU デコードへ自動フォールバックするためコーデック制限は「非対応」ではなく
#             「低速化」。BT.2020 に対応。負 PTS は破棄せず原点を 0 に平行移動する。
#             一方で奇数解像度 (rgb_to_nv12.py の ValueError) が新たな致命傷になった
#     0.9.1 : 入力に関わる仕様は 0.8.1 と同一 (デコーダは VALI(NVDEC) 優先に戻ったが
#             ソフトウェアフォールバックは維持)
#     0.10.0: 字幕・チャプター・添付・データ等を出力へコピーするようになった (コピー不能なものは
#             警告のみでスキップ)。2 本目以降の映像は未処理のままコピーされる。PTS/DTS の無い音声
#             パケットは破棄されずそのまま mux される
#     0.11.1: start_pts 欠落を 0 として扱うようになり、GUI プレビューの TypeError が解消
#     0.12.1: --segments は field_order がインターレースでも、サンプリングした実フレームが
#             プログレッシブなら通す。start_pts より前の非表示フレーム (途中 GOP カット) は捨てる
#     0.12.2: --segments の CFR 要求が無くなり VFR も通す
#     0.12.4: duration が無くてもパケット数とフレームレートから算出して処理する (KeyError にならない)。
#     0.13.0: --deinterlace (既定 off) が追加され、処理中にデインターレースできる。--segments は
#             GPU エンコーダの上限 (H.264 は長辺 4096、HEVC / AV1 は 8192) を超える入力を拒否する。
#     0.13.1: color_space が未設定・未知のとき、幅 1280 以上または高さ 577 以上は BT.709、それ未満は
#             BT.601 として読む。4:2:0 の 8/10bit 以外は CPU デコードに固定される。
#             既定の判定基準はこのバージョン
#     0.8.1+ : 映像の start_time が 0 より大きく 1 フレーム以内だと、mp4 出力で映像だけが 0 秒開始になり
#             コピーされた音声がその分遅れる (movenc の edit list 計算による。B フレーム入り mp4 を
#             ffmpeg 既定のまま mkv に remux すると全ストリームが 1 フレーム遅れてこの条件に当たる)
#     共通    : 未知の color_space タグは BT.709 に読み替えられる (例外にはならず色がずれる。0.13.1 は上記)。
#             duration がストリームにもコンテナにも無いとメタデータ読み取りで KeyError (0.12.3 以前)
#   kukkiri : 0.18.0 (ソース調査。0.15.5 から扱いの変わっていない項目は 0.15.4 で実測)。
#             入力を拒否することはほぼ無く、GPU デコーダが直接読めない入力 (mp4/mov 以外のコンテナ、
#             h264/hevc の 8bit 4:2:0 (hevc は 10bit も可) 以外の映像、aac/mp3/ac3/eac3 以外の音声) は
#             処理前に自動で remux / 再エンコードされる。出力は常に 8bit 4:2:0 の mp4 で、映像は 0 秒から
#             固定フレームレートで打ち直される。判定は「黙って起きる変換・劣化・同期ずれ」の予告が中心

[CmdletBinding(DefaultParameterSetName="Check")]
param(
  [Parameter(ParameterSetName="Check", Mandatory=$true, Position=0)]
  [string]$Path,

  # 判定の基準とするツール。both は lada + jasna (1.x の既定)、all は 3 ツールすべて
  [ValidateSet("lada", "jasna", "kukkiri", "both", "all")]
  [string]$Target = "all",

  [ValidateSet("quick", "standard", "full")]
  [string]$Level = "standard",

  # 判定基準とする jasna のバージョン。0.8.1 でメディア層が PyAV に移行し制約が大きく変わった。
  # -Target が jasna / both / all のときのみ意味を持つ
  [ValidateSet("0.7.2", "0.8.1", "0.9.1", "0.10.0", "0.11.1", "0.12.1", "0.12.2", "0.12.4", "0.13.0", "0.13.1")]
  [string]$JasnaVersion = "0.13.1",

  # jasna の --segments (スマートレンダリング) 使用を前提に厳格な追加チェックを行う (0.8.1 以降)
  [switch]$Segments,

  # 表示言語。auto は OS のカルチャで日本語/英語を判別する
  [ValidateSet("ja", "en", "auto")]
  [string]$Lang = "auto",

  [switch]$Recurse,

  [string]$FFprobePath,
  [string]$FFmpegPath,

  [string]$FixScript,

  # 検査結果ログの出力先。"auto" を指定すると動画ごとに隣へ <動画名>.check.txt を出す。
  # それ以外はパスとして扱い、実行全体を 1 ファイルにまとめる
  [string]$LogFile,

  # バージョンを表示して終了する (検査は行わない)
  [Parameter(ParameterSetName="Version", Mandatory=$true)]
  [switch]$Version
)

$ErrorActionPreference = "Stop"

# ツールのバージョン。リリースごとに更新する (README.md / README.en.md のバージョン行も同時に更新すること)
$ToolVersion = "2.1.0"

# -Target を対象ツールの一覧に展開する。以降の分岐は $Target ではなくこの一覧で行う
$Targets = switch ($Target) {
  "both"  { @("lada", "jasna") }
  "all"   { @("lada", "jasna", "kukkiri") }
  default { @($Target) }
}

# -Version: ffprobe/ffmpeg の検出より前に処理する (ツール未導入でも表示できるように)
if ($Version) {
  Write-Host "Check-VideoInput $ToolVersion"
  exit 0
}

# --- 表示言語の確定 ---
# auto のときは OS のカルチャを見て日本語/英語を選ぶ。明示指定 (ja/en) はそのまま使う。
if ($Lang -eq "auto") {
  $Lang = if ((Get-Culture).TwoLetterISOLanguageName -eq "ja") { "ja" } else { "en" }
}

# --- メッセージカタログ ---
# 表示文字列はすべてここに集約し、キー引き (T 関数) で取得する。補間が要るものは
# String.Format の書式文字列として持ち、呼び出し側で -f で値を埋める。
# 修復コマンドの here-string にはリテラルの { } が無いため -f 化は安全。
$Strings = @{
  ja = @{
    # --- 検出メッセージ ---
    file_zero              = 'ファイルサイズが 0 バイト'
    ffprobe_fail           = 'ffprobe がファイルを解析できません (コンテナ破損の可能性): {0}'
    no_video_stream        = '映像ストリームがありません'
    audio_none             = 'なし'
    fps_unknown            = 'fps不明'
    meta_audio_label       = '音声'
    fps_fail               = 'フレームレートが取得できません (r_frame_rate={0})'
    duration_fail          = 'duration が取得できません (コンテナのインデックス欠落の可能性)。lada-ex / jasna ともメタデータ読み取り時に KeyError で停止する'
    duration_fail_lada     = 'duration が取得できません (コンテナのインデックス欠落の可能性)。lada-ex はメタデータ読み取り時に KeyError で停止する'
    resolution_fail        = '解像度が取得できません'
    vfr_detect             = 'VFR (可変フレームレート) の可能性: r_frame_rate={0:0.###} と avg_frame_rate={1:0.###} が不一致'
    interlace_detect       = 'インターレース素材 (field_order={0})。検出/復元精度が落ちるためデインターレース推奨'
    colorspace_unset       = 'color_space 未設定。jasna は未設定タグを黙って BT.709 として扱うため、実際が BT.601/BT.2020 だと色がずれる'
    colorspace_unset_sized = 'color_space 未設定。jasna は解像度から {0} として扱う ({1}x{2}。幅 1280 以上または高さ 577 以上なら BT.709、それ未満は BT.601)。実際が {3} などそれ以外だと色がずれる'
    colorspace_unsupported = 'color_space={0} は jasna が認識しないタグ。黙って BT.709 に読み替えられるため、実際の色との差がそのまま出力に残る (認識されるのは {1})'
    colorspace_unsupported_sized = 'color_space={0} は jasna が認識しないタグ。解像度から {1} として扱われるため、実際の色との差がそのまま出力に残る (認識されるのは {2})'
    colorrange_unknown     = 'color_range 不明で、pix_fmt={0} からは限定レンジ (tv) と推定できない。lada-ex は TorchCodec→PyAV フォールバック (低速化)'
    lada_ext_folder        = '拡張子 {0} は lada-ex のフォルダ走査で無視される可能性がある (Python の mimetypes が video/* と判定する拡張子のみ対象で、結果は OS 依存)。ファイルを個別に指定すれば処理できる'
    lada_codec_slow        = 'コーデック {0} は lada-ex の NVDEC 対象外 (対象は {1})。TorchCodec を使えず CPU デコードに落ちるため低速化する'
    codec_unsupported      = 'コーデック {0} は jasna (NVDEC) 非対応 — 対応は {1} のみ'
    codec_slow             = 'コーデック {0} は jasna のハードウェアデコード対象外 (対象は {1})。CPU デコードへ黙ってフォールバックするため大幅に低速化する'
    jasna_odd_dims         = '幅または高さが奇数 ({0}x{1})。jasna は NV12 変換で偶数の解像度を要求するため、エンコード開始後に ValueError で停止する'
    jasna_start_pts_missing = 'start_pts がありません。jasna の GUI プレビューが TypeError で停止します (CLI での実行は可能)'
    jasna_hdr              = 'HDR 素材 (color_trc={0})。jasna はトーンマップを一切行わず転送特性をそのまま通すため、白飛び/暗転した出力になります'
    jasna_interlace        = 'インターレース素材 (field_order={0})。jasna はデインターレースを行わないため、櫛状ノイズが出力に残り検出精度も落ちます'
    jasna_interlace_optin  = 'インターレース素材 (field_order={0})。jasna は既定ではデインターレースを行わないため、櫛状ノイズが出力に残り検出精度も落ちます。--deinterlace fast を指定すれば事前の再エンコード無しで処理中にデインターレースできます (jasna は field_order ではなく実画像で判定し、高さ 1088 超は対象外)'
    jasna_chroma           = 'クロマサブサンプリングが 4:2:0 以外 (pix_fmt={0})。jasna は 4:2:0 に間引いて処理するため色解像度が失われます'
    jasna_pixfmt_slow      = 'pix_fmt={0} は jasna のハードウェアデコードの対象外 (対象は 8/10bit の 4:2:0)。CPU でデコードされるため低速'
    jasna_bitdepth_reduced = '{0}bit 素材 (pix_fmt={1})。jasna は {2}bit に落として処理します'
    jasna_extra_streams    = '{0}は jasna の出力に引き継がれず黙って失われます (映像 1 本 + 音声のみが muxing 対象)'
    jasna_stream_subtitle  = '字幕 {0} 本'
    jasna_stream_data      = 'データ {0} 本'
    jasna_stream_attachment = '添付 {0} 本'
    jasna_stream_chapter   = 'チャプター {0} 個'
    jasna_multi_video      = '映像ストリームが {0} 本あります。jasna は先頭の 1 本のみを処理し、残りは出力に含まれません'
    jasna_extra_streams_kept = '{0}は jasna の出力から失われる可能性があります (字幕・チャプター等は出力へコピーされますが、コピーできないストリームは警告ログのみでスキップされます)'
    jasna_stream_data_kept = 'データ {0} 本 (コピー可能なコーデックを持たないものは常に除外)'
    jasna_stream_attachment_kept = '添付 {0} 本 (出力が mkv 以外のとき)'
    jasna_stream_bitmap_sub = 'ビットマップ字幕 {0} 本 (出力コンテナが非対応のとき。mkv なら保持)'
    jasna_multi_video_copied = '映像ストリームが {0} 本あります。jasna は先頭の 1 本のみを処理し、残りは未処理のまま出力にコピーされます (モザイクの残った映像が出力に含まれます)'
    jasna_ext_folder       = '拡張子 {0} は jasna のフォルダ走査対象 ({1}) 外です。ファイルを個別に指定すれば処理できます'
    jasna_audio_no_ts      = 'PTS と DTS の両方が無い音声パケットが {0} 個。jasna はこれらを破棄するため音が欠けます'
    jasna_audio_no_ts_muxed = 'PTS と DTS の両方が無い音声パケットが {0} 個。jasna はこれらをタイムスタンプ未設定のまま mux するため、muxer の推定値で配置され音ずれする恐れがあります'
    seg_codec              = '--segments (スマートレンダリング) はコーデック {0} に非対応 — 対応は {1}'
    seg_pixfmt             = '--segments は pix_fmt {0} に非対応 — 対応は {1}'
    seg_field_order        = '--segments はプログレッシブ素材のみ対応 (field_order={0})'
    seg_field_order_sampled = '--segments はプログレッシブ素材のみ対応 (field_order={0})。0/25/50/75% 地点の実フレームにもインターレースがあります'
    seg_field_order_nosample = '--segments はプログレッシブ素材のみ対応 (field_order={0})。実フレームを読み取れず jasna と同じ再判定ができないため、フラグのみで判定しています'
    seg_h264_10bit         = '10bit の H.264 は --segments 非対応'
    seg_max_side           = '--segments は GPU エンコーダの上限を超える解像度に非対応 ({0} は長辺 {1} px まで、この動画は {2}x{3})。範囲指定をやめて動画全体を処理してください'
    seg_h264_profile       = 'H.264 の profile {0} は --segments 非対応 — 対応は {1}'
    seg_vfr                = '--segments は CFR 必須。r_frame_rate と avg_frame_rate が {0:0.###}% ずれています (許容 0.1%)'
    seg_ext                = '--segments の出力コンテナは {0} のみ。入力の拡張子は {1} なので、出力の拡張子を明示的に指定してください'
    timebase_incompatible  = 'time_base=1/10000000 は TorchCodec exact seek 非互換 → PyAV フォールバック (低速化)。--torch-reader-mode lowlevel なら TorchCodec のまま処理される'
    first_pkt_no_pts       = '先頭パケットの PTS がありません (壊れた AVI などのパターン。フレームのタイムスタンプが信頼できない)'
    first_pkt_unreadable   = '先頭パケットを読み取れません (コンテナ破損の可能性)'
    neg_pts_large          = '異常に大きい負の開始 PTS (first_pts={0}, {1})。PyAV フォールバックで PTS<0 のフレームが出力から欠けるうえ、Intel QSV ではドライバクラッシュ回避のため VAAPI に強制される'
    neg_pts                = '負の開始 PTS (first_pts={0})。TorchCodec/NVDEC で同期破綻するため PyAV フォールバック (低速化)。さらに PyAV リーダーは PTS<0 のフレームを捨てるため、その区間は出力から欠ける (--torch-reader-mode lowlevel なら TorchCodec のまま処理)'
    neg_pts_jasna          = '負の PTS のフレームは jasna ではデコード時に黙って捨てられる (先頭欠け・AV ずれの原因)'
    neg_pts_jasna_kept     = 'jasna は負の PTS のフレームを破棄せず、先頭を 0 に平行移動する。ただし重複/非単調な PTS は +1 されるため微小な時刻ずれが残る'
    jasna_short_start      = '映像の start_time が {0:0.###}s (1 フレーム以内)。jasna は映像を元の時刻のままエンコードするが、mp4 出力の muxer が 1 フレーム以内の初期遅延を edit list に残さないため映像だけが 0 秒開始になり、コピーされる音声が約 {1} ms 遅れる (B フレーム入り mp4 を mkv に remux したときに付く遅延が典型)'
    neg_start_time         = '負の start_time ({0:0.###}s)。TorchCodec→PyAV フォールバック (低速化)'
    pktscan_fail           = 'パケットスキャンを実行できませんでした'
    pktscan_missing_pts    = 'PTS の無いパケットが {0} / {1} 個。フレームの時刻が決められず AV 同期が破綻する'
    pktscan_neg_pts        = '負の PTS のパケットが {0} 個'
    pktscan_dup_pts        = 'PTS が重複するパケットが {0} 個 (同時刻フレームの混在 = mux 不良)。少数ならそのまま処理が通ることも多いが、多いと再生のカクつきや AV 同期ずれの原因になる'
    pktscan_dts_backward   = 'DTS が逆行する箇所が {0} 個 (デコード順の破綻。シーク/デコードが不安定になる)'
    pktscan_gap            = 'PTS に大きなギャップが {0} 箇所 (最大 {1:0.##}s)。lada-ex で AV 同期ずれの原因になるパターン'
    pktscan_fps_mismatch   = 'ヘッダの avg_frame_rate={0:0.###} と実測 FPS (パケット数/duration)={1:0.###} が 0.05 以上ずれている。lada-ex はヘッダを信用せず実測 FPS に置き換えて処理する (出力の fps が変わりうる)'
    pktscan_duration_corrupt = '実測 FPS (パケット {0} 個 / duration {1:0.##}s) が 120 を超えてヘッダ FPS {2:0.###} と矛盾する。lada-ex は duration を破損とみなし {3:0.##}s に補正して処理する'
    decode_error           = 'デコードエラー {0} 件 (ビットストリーム破損): {1}'
    kukkiri_remux          = 'コンテナ ({0}) は kukkiri の GPU デコーダが直接読めない (読めるのは mp4/mov)。処理前に一時フォルダへ MP4 として自動 remux される (無劣化。元ファイルと同程度の空き容量と時間が必要)'
    kukkiri_reencode       = '映像 ({0} / {1}) は kukkiri の GPU デコーダが直接読めない (読めるのは h264 の yuv420p/yuvj420p と hevc の yuv420p/yuvj420p/yuv420p10le)。処理前に 8bit 4:2:0 の {2} へ自動で再エンコードされ、復元時のエンコードと合わせて 2 世代の劣化になる'
    kukkiri_field_coded    = 'H.264 がフィールド単位で符号化されている (PAFF)。kukkiri の GPU デコーダが直接読めないため、処理前に自動で再エンコードされる (デインターレースはされず、2 世代の劣化になる)'
    kukkiri_unshown_lead   = '表示されない先頭フレームが {0} 個ある (再エンコードせずに切り出した mp4/mov)。kukkiri は同期ずれを防ぐため処理前に 8bit 4:2:0 の {1} へ自動で再エンコードし、復元時のエンコードと合わせて 2 世代の劣化になる'
    kukkiri_audio_reencode = '音声 ({0}) は kukkiri の mp4 出力へコピーできない (コピーできるのは aac/mp3/ac3/eac3)。1 本でも該当すると全音声トラックが AAC 192 kbps に再エンコードされる'
    kukkiri_bitdepth       = '{0}bit 素材 (pix_fmt={1})。kukkiri の出力は常に 8bit 4:2:0'
    kukkiri_hdr            = 'HDR 素材 (color_trc={0})。kukkiri はトーンマップを行わず、8bit・色タグ無しで出力するため、HDR として再生されず明るさと色が変わる'
    kukkiri_streams_lost   = '{0}は kukkiri の出力に引き継がれない (mp4 出力に入るのは映像 1 本・全音声・テキスト字幕・チャプターのみ。タイトル等のグローバルメタデータも失われる)'
    kukkiri_stream_subtitle_mkv = '画像字幕など mp4 に入らない字幕 {0} 本 (-o で .mkv を指定すれば残る)'
    kukkiri_stream_attachment_mkv = '添付 {0} 本 (-o で .mkv を指定すれば残る)'
    kukkiri_stream_video   = '2 本目以降の映像 {0} 本'
    kukkiri_max_side       = '長辺が 4096 px を超える ({0}x{1})。--vr を付けない限り、kukkiri は長辺 4096 px に縮小して出力する'
    kukkiri_video_delay    = '映像がコンテナの開始より {0:0.###}s 遅れて始まる。kukkiri は映像を 0 秒から打ち直し、音声はコンテナの開始を基準に置くため、出力では映像が音声より約 {1} ms 早まる'
    kukkiri_fps_restamp    = 'r_frame_rate={0:0.###} が極端に高く、フレームの間隔が不均一 (平均 {1:0.###} fps)。kukkiri はフレームの複製で時刻を合わせられず、平均に近いフレームレートで打ち直すため、動きのタイミングが均され音声とずれうる'
    kukkiri_interlace      = 'インターレース素材 (field_order={0})。kukkiri はデインターレースを行わず、櫛状ノイズがプログレッシブの映像として焼き込まれる。検出精度も落ちる'
    kukkiri_odd_dims       = '幅または高さが奇数 ({0}x{1})。kukkiri の出力は偶数の解像度になり、画素の縦横比で表示サイズを合わせる (実測: 641x361 → 642x362)'
    kukkiri_ext_folder     = '拡張子 {0} は kukkiri のフォルダ走査対象 ({1}) 外。ファイルを個別に指定すれば処理できる'
    kukkiri_name_skipped   = 'ファイル名に ".kukkiri" を含むため、kukkiri のフォルダ走査では自身の出力とみなされ除外される。ファイルを個別に指定すれば処理できる'

    # --- 修復コマンド ---
    fix_genpts = @'
[PTS 異常] PTS を再生成して mkv に remux (無劣化・高速):
  ffmpeg -fflags +genpts -i "{0}" -map 0 -map -0:d -c copy -avoid_negative_ts disabled "{1}_fixed.mkv"
'@
    fix_zero_start = @'
[映像の開始遅延] 開始時刻を 0 に揃えて mkv に remux (無劣化・高速):
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -avoid_negative_ts disabled{2} "{1}_zerostart.mkv"
'@
    fix_remux = @'
[コンテナ問題] mkv に remux (無劣化・高速)。コンテナ破損ならこれで直ることが多い:
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -avoid_negative_ts disabled "{1}_remux.mkv"
  ※ ffprobe 自体が失敗する場合は -err_detect ignore_err を -i の前に追加
'@
    fix_jasna_reencode = @'
[jasna 非対応コーデック] HEVC (NVENC) に再エンコード:
  ffmpeg -i "{0}" -map 0 -map -0:d{2} -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_hevc.mkv"
  ※ DVD ソース (mpeg2) でインターレースの場合は -vf bwdif を必ず付ける
'@
    fix_reencode_speed = @'
[ハードウェアデコード対象外] 処理自体は通るため対処は任意。速度を優先するなら HEVC (NVENC) に再エンコード:
  ffmpeg -i "{0}" -map 0 -map -0:d{2} -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_hevc.mkv"
  ※ 再エンコードは画質劣化を伴う。1 回しか処理しないなら低速のまま通す方が有利なことも多い
'@
    fix_color_convert = @'
[HDR 素材] トーンマップして BT.709 (SDR) へ変換 (再エンコード):
  ffmpeg -i "{0}" -vf "zscale=t=linear:npl=100,tonemap=hable,zscale=t=bt709:m=bt709:r=tv,format=yuv420p" -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_bt709.mkv"
  ※ HDR でない SDR 素材 (例: smpte240m) なら zscale 部分を -vf "colorspace=bt709,format=yuv420p" に置換
'@
    fix_color_tag_meta = @'
[色空間タグ欠落] 実際の色が BT.709 なら、メタデータを書き込むだけで直る (無劣化):
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -bsf:v:0 {2}=colour_primaries=1:transfer_characteristics=1:matrix_coefficients=1 -avoid_negative_ts disabled "{1}_tagged.mkv"
  ※ SD (DVD) 素材で実際の色が BT.601 なら colour_primaries=5:transfer_characteristics=6:matrix_coefficients=5
'@
    fix_color_tag_meta_sized = @'
[色空間タグ欠落] 実際の色が {3} なら jasna の推定どおりなので対処不要。タグを明示しておく場合 (無劣化):
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -bsf:v:0 {2}={4} -avoid_negative_ts disabled "{1}_tagged.mkv"
  ※ 実際の色が {5} なら推定が外れるため {6} にする
'@
    fix_color_tag_reencode = @'
[色空間タグ欠落] {2} はビットストリームへのタグ書き込み不可。
  jasna は {3} として扱うため、実際の色が {3} なら対処不要。タグを明示する場合は再エンコード:
  ffmpeg -i "{0}" -map 0 -map -0:d -c:v hevc_nvenc -preset p5 -cq 19 {4} -c:a copy -avoid_negative_ts disabled "{1}_tagged.mkv"
  ※ 実際の色が {5} なら色がずれるため {6} にする
'@
    fix_range_tag_meta = @'
[色レンジ不明] 通常の動画は limited (TV) レンジ。タグを付けて remux (無劣化):
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -bsf:v:0 {2}=video_full_range_flag=0 -avoid_negative_ts disabled "{1}_range.mkv"
  ※ pix_fmt が yuvj* (フルレンジ) なら video_full_range_flag=1 にする
'@
    fix_range_tag_reencode = @'
[色レンジ不明] {2} は無劣化でのレンジタグ書き込み不可。
  lada-ex は PyAV フォールバックで処理自体は可能 (低速化のみ)。気になる場合は再エンコード:
  ffmpeg -i "{0}" -map 0 -map -0:d -c:v hevc_nvenc -preset p5 -cq 19 -color_range tv -c:a copy -avoid_negative_ts disabled "{1}_range.mkv"
'@
    fix_vfr = @'
[VFR / PTS ギャップ] remux では直らない。確実に直すには CFR 化の再エンコード:
  ffmpeg -i "{0}" -fps_mode cfr -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_cfr.mkv"
  ※ 画質劣化を伴うので、まず無加工のまま処理して AV ずれが出た場合のみ実施を推奨
'@
    fix_interlace = @'
[インターレース] デインターレースして再エンコード:
  ffmpeg -i "{0}" -vf bwdif -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_deint.mkv"
'@
    fix_reencode_broken = @'
[ビットストリーム破損] 壊れた部分を読み飛ばしつつ再エンコードで作り直す:
  ffmpeg -err_detect ignore_err -i "{0}" -map 0 -map -0:d -c:v hevc_nvenc -preset p5 -cq 19 -c:a aac -avoid_negative_ts disabled "{1}_repaired.mkv"
  ※ 破損箇所のフレームは欠落/乱れる。元データの再入手が可能ならそちらを推奨
'@
    fix_even_dims = @'
[奇数解像度] 偶数に切り詰めて再エンコード:
  ffmpeg -i "{0}" -vf "crop=trunc(iw/2)*2:trunc(ih/2)*2" -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_even.mkv"
  ※ 端が 1px 削られる。削りたくない場合は -vf "pad=ceil(iw/2)*2:ceil(ih/2)*2" でパディングする
'@
    fix_pixfmt_420 = @'
[クロマ / ビット深度] 8bit 4:2:0 に変換して再エンコード:
  ffmpeg -i "{0}" -vf format=yuv420p -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_420.mkv"
'@

    # --- 判定ラベル ---
    verdict_ok   = 'OK'
    verdict_warn = '注意'
    verdict_fail = 'NG'

    # --- 表示ラベル ---
    label_metadata = 'メタデータ'
    no_problems    = '問題は見つかりませんでした'
    label_verdict  = '判定'
    label_fixes    = '--- 対処 ---'
    summary_header = '=== サマリ ==='
    scan_target    = 'チェック対象: {0} ファイル / Target={1} / Level={2}'
    scope_lada     = '(lada-ex) '
    scope_jasna    = '(jasna {0}) '
    scope_kukkiri  = '(kukkiri) '
    scope_lada_jasna = '(lada-ex / jasna) '
    label_lada     = 'lada-ex'
    label_jasna    = 'jasna {0}'
    label_kukkiri  = 'kukkiri'
    scan_jasna_spec = 'jasna 仕様バージョン: {0}{1}'
    scan_kukkiri_spec = 'kukkiri 仕様バージョン: {0}'
    segments_suffix = ' (--segments チェック有効)'

    # --- エラー ---
    err_path_notfound = 'ERROR: パスが見つかりません: {0}'
    err_no_video      = 'ERROR: 対象の動画ファイルが見つかりません: {0}'
    err_tool_override = 'ERROR: 指定された {0} が見つかりません: {1}'
    err_tool_notfound = 'ERROR: {0} が見つかりません。PATH に追加するか、環境変数 FFMPEG_BIN_DIR で ffmpeg/ffprobe の置き場所を指定するか、-{0}Path で明示してください'

    # --- 修復スクリプト書き出し ---
    fixscript_h1      = '# Check-VideoInput 対処コマンド集'
    fixscript_h2      = '# 生成日時: {0} / Target={1} / Level={2}'
    fixscript_h2b     = '# jasna 仕様バージョン: {0}{1}'
    fixscript_h2c     = '# kukkiri 仕様バージョン: {0}'
    fixscript_h3      = '# 各 ffmpeg 行はそのまま実行可能。# の行は説明/注記。不要な対処は削除してから実行すること'
    fixscript_h4      = '# 同一ファイルに複数の対処がある場合、それぞれ別の出力ファイルを作る。必要なものだけ残すこと'
    fixscript_none    = '# 対処が必要なファイルはありませんでした'
    fixscript_written = '対処コマンドを出力しました: {0} ({1} ファイル分)'

    # --- 検査結果ログ書き出し ---
    log_header       = 'Check-VideoInput {0} — 検査ログ  生成日時: {1}'
    log_path         = '対象パス: {0}'
    log_cond         = 'Target={0} / Level={1}'
    log_exit         = '終了コード: {0} (0=問題なし / 1=WARN のみ / 2=FAIL あり)'
    log_written      = '検査ログを出力しました: {0}'
    log_written_auto = '検査ログを出力しました: {0} ファイル分 (各動画の隣に .check.txt)'
    log_err          = 'WARNING: 検査ログを書き出せませんでした: {0}'
  }
  en = @{
    # --- detection messages ---
    file_zero              = 'File size is 0 bytes'
    ffprobe_fail           = 'ffprobe cannot parse the file (possible container corruption): {0}'
    no_video_stream        = 'No video stream'
    audio_none             = 'none'
    fps_unknown            = 'fps unknown'
    meta_audio_label       = 'audio'
    fps_fail               = 'Cannot determine frame rate (r_frame_rate={0})'
    duration_fail          = 'Cannot determine duration (container index may be missing). Both lada-ex and jasna abort with a KeyError while reading metadata'
    duration_fail_lada     = 'Cannot determine duration (container index may be missing). lada-ex aborts with a KeyError while reading metadata'
    resolution_fail        = 'Cannot determine resolution'
    vfr_detect             = 'Possible VFR (variable frame rate): r_frame_rate={0:0.###} and avg_frame_rate={1:0.###} differ'
    interlace_detect       = 'Interlaced source (field_order={0}). Deinterlacing recommended; detection/restoration accuracy drops otherwise'
    colorspace_unset       = 'color_space not set. jasna silently treats unset tags as BT.709, so colors shift if the source is actually BT.601/BT.2020'
    colorspace_unset_sized = 'color_space not set. jasna picks {0} from the frame size ({1}x{2}; BT.709 from 1280 wide or above 576 lines, BT.601 below). Colors shift if the source is actually something else, such as {3}'
    colorspace_unsupported = 'color_space={0} is a tag jasna does not recognize. It is silently coerced to BT.709, so any mismatch with the real colors carries into the output (recognized: {1})'
    colorspace_unsupported_sized = 'color_space={0} is a tag jasna does not recognize. It is read as {1}, chosen from the frame size, so any mismatch with the real colors carries into the output (recognized: {2})'
    colorrange_unknown     = 'color_range unknown, and pix_fmt={0} does not let lada-ex infer limited (tv) range. It falls back from TorchCodec to PyAV (slower)'
    lada_ext_folder        = 'Extension {0} may be skipped by lada-ex''s folder scan (only extensions that Python''s mimetypes classifies as video/* are picked up, and the result is OS-dependent). Passing the file individually still works'
    lada_codec_slow        = 'Codec {0} is outside lada-ex''s NVDEC set ({1}). TorchCodec cannot be used, so it falls back to CPU decoding, which is slower'
    codec_unsupported      = 'Codec {0} is not supported by jasna (NVDEC) — only {1} are supported'
    codec_slow             = 'Codec {0} is outside jasna''s hardware-decode set ({1}). It silently falls back to CPU decoding, which is much slower'
    jasna_odd_dims         = 'Odd width or height ({0}x{1}). jasna requires even dimensions for NV12 conversion and aborts with a ValueError after encoding has started'
    jasna_start_pts_missing = 'start_pts is missing. jasna''s GUI preview aborts with a TypeError (CLI runs still work)'
    jasna_hdr              = 'HDR source (color_trc={0}). jasna performs no tone mapping and passes the transfer characteristics through, so the output looks blown out or crushed'
    jasna_interlace        = 'Interlaced source (field_order={0}). jasna does not deinterlace, so combing remains in the output and detection accuracy drops'
    jasna_interlace_optin  = 'Interlaced source (field_order={0}). jasna does not deinterlace by default, so combing remains in the output and detection accuracy drops. Pass --deinterlace fast to deinterlace during processing without re-encoding first (jasna decides from the picture, not field_order, and skips videos taller than 1088)'
    jasna_chroma           = 'Chroma subsampling is not 4:2:0 (pix_fmt={0}). jasna subsamples to 4:2:0, losing color resolution'
    jasna_pixfmt_slow      = 'pix_fmt={0} is outside jasna''s hardware decoding (8/10-bit 4:2:0 only). It is decoded on the CPU, which is slower'
    jasna_bitdepth_reduced = '{0}-bit source (pix_fmt={1}). jasna reduces it to {2}-bit'
    jasna_extra_streams    = '{0} will be silently lost — jasna muxes only the first video stream plus the audio streams'
    jasna_stream_subtitle  = '{0} subtitle stream(s)'
    jasna_stream_data      = '{0} data stream(s)'
    jasna_stream_attachment = '{0} attachment stream(s)'
    jasna_stream_chapter   = '{0} chapter(s)'
    jasna_multi_video      = '{0} video streams found. jasna processes only the first one; the rest are absent from the output'
    jasna_extra_streams_kept = '{0} may be lost from jasna''s output (subtitles, chapters, etc. are copied to the output, but streams that cannot be copied are skipped with only a log warning)'
    jasna_stream_data_kept = '{0} data stream(s) (always dropped when they have no copyable codec)'
    jasna_stream_attachment_kept = '{0} attachment stream(s) (when the output is not mkv)'
    jasna_stream_bitmap_sub = '{0} bitmap subtitle stream(s) (when the output container does not support them; kept in mkv)'
    jasna_multi_video_copied = '{0} video streams found. jasna processes only the first one; the rest are copied to the output unprocessed (the output will contain video with the mosaic still in place)'
    jasna_ext_folder       = 'Extension {0} is outside jasna''s folder-scan list ({1}). Passing the file individually still works'
    jasna_audio_no_ts      = '{0} audio packets have neither PTS nor DTS. jasna drops them, causing audio dropouts'
    jasna_audio_no_ts_muxed = '{0} audio packets have neither PTS nor DTS. jasna muxes them with unset timestamps, so the muxer places them at guessed times and audio may drift out of sync'
    seg_codec              = '--segments (smart rendering) does not support codec {0} — supported: {1}'
    seg_pixfmt             = '--segments does not support pix_fmt {0} — supported: {1}'
    seg_field_order        = '--segments supports progressive sources only (field_order={0})'
    seg_field_order_sampled = '--segments supports progressive sources only (field_order={0}). Frames sampled at 0/25/50/75% are interlaced as well'
    seg_field_order_nosample = '--segments supports progressive sources only (field_order={0}). The frames could not be read to re-check them the way jasna does, so this verdict is based on the flag alone'
    seg_h264_10bit         = '10-bit H.264 is not supported by --segments'
    seg_max_side           = '--segments does not support sizes beyond the GPU encoder limit ({0} stops at {1} px on the longer side, and this video is {2}x{3}). Restore the whole video instead of ranges'
    seg_h264_profile       = 'H.264 profile {0} is not supported by --segments — supported: {1}'
    seg_vfr                = '--segments requires CFR. r_frame_rate and avg_frame_rate differ by {0:0.###}% (tolerance 0.1%)'
    seg_ext                = '--segments only writes {0} containers. The input extension is {1}, so specify the output extension explicitly'
    timebase_incompatible  = 'time_base=1/10000000 is incompatible with TorchCodec exact seek → PyAV fallback (slower). With --torch-reader-mode lowlevel it stays on TorchCodec'
    first_pkt_no_pts       = 'First packet has no PTS (a pattern seen in broken AVIs; frame timestamps cannot be trusted)'
    first_pkt_unreadable   = 'Cannot read the first packet (possible container corruption)'
    neg_pts_large          = 'Abnormally large negative start PTS (first_pts={0}, {1}). The PyAV fallback drops frames with PTS<0 from the output, and on Intel QSV this forces VAAPI to avoid a driver crash'
    neg_pts                = 'Negative start PTS (first_pts={0}). Sync breaks on TorchCodec/NVDEC, so it falls back to PyAV (slower). The PyAV reader also drops frames with PTS<0, so that span is missing from the output (with --torch-reader-mode lowlevel it stays on TorchCodec)'
    neg_pts_jasna          = 'Frames with negative PTS are silently dropped by jasna during decoding (causes missing head / AV desync)'
    neg_pts_jasna_kept     = 'jasna does not drop negative-PTS frames; it shifts the origin to 0. Duplicate/non-monotonic PTS values are bumped by +1, leaving small timing shifts'
    jasna_short_start      = 'Video start_time is {0:0.###}s (within one frame). jasna encodes the video at its original timestamps, but the mp4 muxer does not keep an initial delay shorter than one frame in the edit list, so only the video is pulled to 0s and the copied audio starts about {1} ms late (typical of a B-frame mp4 remuxed to mkv)'
    neg_start_time         = 'Negative start_time ({0:0.###}s). TorchCodec→PyAV fallback (slower)'
    pktscan_fail           = 'Could not run the packet scan'
    pktscan_missing_pts    = '{0} of {1} packets have no PTS. Frame times cannot be determined and AV sync breaks'
    pktscan_neg_pts        = '{0} packets have a negative PTS'
    pktscan_dup_pts        = '{0} packets have duplicate PTS (same-time frames mixed in = bad mux). A few often pass fine, but many cause playback stutter and AV desync'
    pktscan_dts_backward   = '{0} places where DTS goes backward (broken decode order; seeking/decoding becomes unstable)'
    pktscan_gap            = '{0} large PTS gaps (max {1:0.##}s). A pattern that causes AV desync in lada-ex'
    pktscan_fps_mismatch   = 'Header avg_frame_rate={0:0.###} and measured FPS (packets/duration)={1:0.###} differ by more than 0.05. lada-ex distrusts the header and processes with the measured FPS (the output fps may change)'
    pktscan_duration_corrupt = 'Measured FPS ({0} packets / duration {1:0.##}s) exceeds 120 and contradicts the header FPS {2:0.###}. lada-ex treats the duration as corrupted and corrects it to {3:0.##}s'
    decode_error           = '{0} decode errors (bitstream corruption): {1}'
    kukkiri_remux          = 'The container ({0}) is not directly readable by kukkiri''s GPU decoder (mp4/mov only). It is remuxed to MP4 in the temp folder before restoring (lossless; needs about the file''s size in free space, plus time)'
    kukkiri_reencode       = 'The video ({0} / {1}) is not directly readable by kukkiri''s GPU decoder (readable: h264 in yuv420p/yuvj420p, hevc in yuv420p/yuvj420p/yuv420p10le). It is re-encoded to 8-bit 4:2:0 {2} before restoring, so with the restore''s own encode the output is two generations down'
    kukkiri_field_coded    = 'The H.264 stream is field-coded (PAFF). kukkiri''s GPU decoder cannot read it directly, so it is re-encoded before restoring (not deinterlaced; two generations of loss)'
    kukkiri_unshown_lead   = 'The file starts with {0} frames that are not shown (an mp4/mov cut without re-encoding). To keep audio sync, kukkiri re-encodes it to 8-bit 4:2:0 {1} before restoring, so with the restore''s own encode the output is two generations down'
    kukkiri_audio_reencode = 'Audio ({0}) cannot be copied into kukkiri''s mp4 output (copyable: aac/mp3/ac3/eac3). If any track is affected, every audio track is re-encoded to AAC 192 kbps'
    kukkiri_bitdepth       = '{0}-bit source (pix_fmt={1}). kukkiri always writes 8-bit 4:2:0'
    kukkiri_hdr            = 'HDR source (color_trc={0}). kukkiri performs no tone mapping and writes 8-bit video without color tags, so the output does not play as HDR and its brightness and colors change'
    kukkiri_streams_lost   = '{0} will not be carried into kukkiri''s output (an mp4 output keeps one video stream, all audio streams, text subtitles and chapters; global metadata such as the title is lost as well)'
    kukkiri_stream_subtitle_mkv = '{0} subtitle stream(s) mp4 cannot hold, such as image subtitles (kept if -o names an .mkv)'
    kukkiri_stream_attachment_mkv = '{0} attachment stream(s) (kept if -o names an .mkv)'
    kukkiri_stream_video   = '{0} extra video stream(s)'
    kukkiri_max_side       = 'The longer side exceeds 4096 px ({0}x{1}). Unless --vr is given, kukkiri downscales the output to 4096 px on the longer side'
    kukkiri_video_delay    = 'The video starts {0:0.###}s after the container start. kukkiri restamps the video from 0s and places the audio relative to the container start, so in the output the video runs about {1} ms ahead of the audio'
    kukkiri_fps_restamp    = 'r_frame_rate={0:0.###} is extremely high and the frames are unevenly spaced (average {1:0.###} fps). kukkiri cannot repeat frames to match the timing and restamps at about the average, which evens out the motion timing and can drift from the audio'
    kukkiri_interlace      = 'Interlaced source (field_order={0}). kukkiri does not deinterlace, so combing is baked into a progressive output, and detection accuracy drops'
    kukkiri_odd_dims       = 'Odd width or height ({0}x{1}). kukkiri''s output gets even dimensions, with the pixel aspect ratio adjusted to keep the display size (measured: 641x361 → 642x362)'
    kukkiri_ext_folder     = 'Extension {0} is outside kukkiri''s folder-scan list ({1}). Passing the file individually still works'
    kukkiri_name_skipped   = 'The file name contains ".kukkiri", so kukkiri''s folder scan treats it as its own output and skips it. Passing the file individually still works'

    # --- fix commands ---
    fix_genpts = @'
[PTS problem] Regenerate PTS and remux to mkv (lossless, fast):
  ffmpeg -fflags +genpts -i "{0}" -map 0 -map -0:d -c copy -avoid_negative_ts disabled "{1}_fixed.mkv"
'@
    fix_zero_start = @'
[Video start delay] Realign the start to 0 and remux to mkv (lossless, fast):
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -avoid_negative_ts disabled{2} "{1}_zerostart.mkv"
'@
    fix_remux = @'
[Container problem] Remux to mkv (lossless, fast). Often fixes container corruption:
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -avoid_negative_ts disabled "{1}_remux.mkv"
  Note: if ffprobe itself fails, add -err_detect ignore_err before -i
'@
    fix_jasna_reencode = @'
[jasna-unsupported codec] Re-encode to HEVC (NVENC):
  ffmpeg -i "{0}" -map 0 -map -0:d{2} -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_hevc.mkv"
  Note: for interlaced DVD sources (mpeg2), always add -vf bwdif
'@
    fix_reencode_speed = @'
[Outside the hardware-decode set] Processing still works, so this is optional. For speed, re-encode to HEVC (NVENC):
  ffmpeg -i "{0}" -map 0 -map -0:d{2} -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_hevc.mkv"
  Note: re-encoding degrades quality. If you only process the file once, taking the slow path is often the better trade
'@
    fix_color_convert = @'
[HDR source] Tone-map and convert to BT.709 (SDR) (re-encode):
  ffmpeg -i "{0}" -vf "zscale=t=linear:npl=100,tonemap=hable,zscale=t=bt709:m=bt709:r=tv,format=yuv420p" -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_bt709.mkv"
  Note: for non-HDR SDR sources (e.g. smpte240m), replace the zscale part with -vf "colorspace=bt709,format=yuv420p"
'@
    fix_color_tag_meta = @'
[Missing color space tag] If the actual colors are BT.709, just writing the metadata fixes it (lossless):
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -bsf:v:0 {2}=colour_primaries=1:transfer_characteristics=1:matrix_coefficients=1 -avoid_negative_ts disabled "{1}_tagged.mkv"
  Note: for SD (DVD) sources whose actual colors are BT.601, use colour_primaries=5:transfer_characteristics=6:matrix_coefficients=5
'@
    fix_color_tag_meta_sized = @'
[Missing color space tag] If the actual colors are {3}, jasna already guesses right and no action is needed. To write the tag explicitly (lossless):
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -bsf:v:0 {2}={4} -avoid_negative_ts disabled "{1}_tagged.mkv"
  Note: if the actual colors are {5}, the guess is wrong; use {6}
'@
    fix_color_tag_reencode = @'
[Missing color space tag] {2} does not support writing tags into the bitstream.
  jasna reads it as {3}, so no action is needed if the actual colors are {3}. To tag it explicitly, re-encode:
  ffmpeg -i "{0}" -map 0 -map -0:d -c:v hevc_nvenc -preset p5 -cq 19 {4} -c:a copy -avoid_negative_ts disabled "{1}_tagged.mkv"
  Note: if the actual colors are {5}, colors shift; use {6} instead
'@
    fix_range_tag_meta = @'
[Unknown color range] Most videos use limited (TV) range. Add the tag and remux (lossless):
  ffmpeg -i "{0}" -map 0 -map -0:d -c copy -bsf:v:0 {2}=video_full_range_flag=0 -avoid_negative_ts disabled "{1}_range.mkv"
  Note: if pix_fmt is yuvj* (full range), use video_full_range_flag=1 instead
'@
    fix_range_tag_reencode = @'
[Unknown color range] {2} does not support lossless range-tag writing.
  lada-ex can still process it via PyAV fallback (only slower). Re-encode if it bothers you:
  ffmpeg -i "{0}" -map 0 -map -0:d -c:v hevc_nvenc -preset p5 -cq 19 -color_range tv -c:a copy -avoid_negative_ts disabled "{1}_range.mkv"
'@
    fix_vfr = @'
[VFR / PTS gap] Remux does not fix this. To fix reliably, re-encode to CFR:
  ffmpeg -i "{0}" -fps_mode cfr -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_cfr.mkv"
  Note: this degrades quality, so first try processing as-is and only do this if AV desync appears
'@
    fix_interlace = @'
[Interlaced] Deinterlace and re-encode:
  ffmpeg -i "{0}" -vf bwdif -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_deint.mkv"
'@
    fix_reencode_broken = @'
[Bitstream corruption] Skip the broken parts and rebuild by re-encoding:
  ffmpeg -err_detect ignore_err -i "{0}" -map 0 -map -0:d -c:v hevc_nvenc -preset p5 -cq 19 -c:a aac -avoid_negative_ts disabled "{1}_repaired.mkv"
  Note: frames at corrupted spots will be missing/glitched. If you can re-obtain the source, prefer that
'@
    fix_even_dims = @'
[Odd dimensions] Crop to even dimensions and re-encode:
  ffmpeg -i "{0}" -vf "crop=trunc(iw/2)*2:trunc(ih/2)*2" -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_even.mkv"
  Note: this shaves 1px off an edge. To pad instead, use -vf "pad=ceil(iw/2)*2:ceil(ih/2)*2"
'@
    fix_pixfmt_420 = @'
[Chroma / bit depth] Convert to 8-bit 4:2:0 and re-encode:
  ffmpeg -i "{0}" -vf format=yuv420p -c:v hevc_nvenc -preset p5 -cq 19 -c:a copy -avoid_negative_ts disabled "{1}_420.mkv"
'@

    # --- verdict labels ---
    verdict_ok   = 'OK'
    verdict_warn = 'WARN'
    verdict_fail = 'NG'

    # --- display labels ---
    label_metadata = 'Metadata'
    no_problems    = 'No problems found'
    label_verdict  = 'Verdict'
    label_fixes    = '--- Fixes ---'
    summary_header = '=== Summary ==='
    scan_target    = 'Checking {0} file(s) / Target={1} / Level={2}'
    scope_lada     = '(lada-ex) '
    scope_jasna    = '(jasna {0}) '
    scope_kukkiri  = '(kukkiri) '
    scope_lada_jasna = '(lada-ex / jasna) '
    label_lada     = 'lada-ex'
    label_jasna    = 'jasna {0}'
    label_kukkiri  = 'kukkiri'
    scan_jasna_spec = 'jasna spec version: {0}{1}'
    scan_kukkiri_spec = 'kukkiri spec version: {0}'
    segments_suffix = ' (--segments checks enabled)'

    # --- errors ---
    err_path_notfound = 'ERROR: Path not found: {0}'
    err_no_video      = 'ERROR: No target video files found: {0}'
    err_tool_override = 'ERROR: The specified {0} was not found: {1}'
    err_tool_notfound = 'ERROR: {0} not found. Add it to PATH, set the FFMPEG_BIN_DIR environment variable to the ffmpeg/ffprobe folder, or specify it with -{0}Path'

    # --- fix-script output ---
    fixscript_h1      = '# Check-VideoInput fix command collection'
    fixscript_h2      = '# Generated: {0} / Target={1} / Level={2}'
    fixscript_h2b     = '# jasna spec version: {0}{1}'
    fixscript_h2c     = '# kukkiri spec version: {0}'
    fixscript_h3      = '# Each ffmpeg line is runnable as-is. Lines starting with # are descriptions/notes. Delete unneeded fixes before running'
    fixscript_h4      = '# When one file has multiple fixes, each produces a separate output file. Keep only the ones you need'
    fixscript_none    = '# No files needed fixing'
    fixscript_written = 'Wrote fix commands: {0} (for {1} file(s))'

    # --- check-log output ---
    log_header       = 'Check-VideoInput {0} — check log  Generated: {1}'
    log_path         = 'Target path: {0}'
    log_cond         = 'Target={0} / Level={1}'
    log_exit         = 'Exit code: {0} (0=no problems / 1=WARN only / 2=FAIL present)'
    log_written      = 'Wrote check log: {0}'
    log_written_auto = 'Wrote check logs for {0} file(s) (.check.txt next to each video)'
    log_err          = 'WARNING: Failed to write the check log: {0}'
  }
}

# 表示文字列の取得。未訳キーは日本語にフォールバックする。
# ja/en 双方に無いキーはキー名自体を返す — $null を返すとメッセージが空欄になり、
# 綴り間違いが出力を見ても気付けなくなるため
function T([string]$Key) {
  $t = $Strings[$Lang]
  if ($t.ContainsKey($Key)) { return $t[$Key] }
  if ($Strings['ja'].ContainsKey($Key)) { return $Strings['ja'][$Key] }
  return "<$Key>"
}

# --- ffprobe / ffmpeg の自動検出 ---
# 優先順位: -FFprobePath/-FFmpegPath で明示指定 → PATH → 環境変数 FFMPEG_BIN_DIR
# 環境変数を設定しない場合は PATH 上の ffmpeg/ffprobe を使う (通常はこれで十分)。
function Find-Tool([string]$Name, [string]$Override) {
  if ($Override) {
    if (Test-Path $Override) { return $Override }
    Write-Host ((T 'err_tool_override') -f $Name, $Override) -ForegroundColor Red
    exit 2
  }
  $candidates = @(
    (Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Source)
  )
  if ($env:FFMPEG_BIN_DIR) {
    $candidates += (Join-Path $env:FFMPEG_BIN_DIR "$Name.exe")
  }
  foreach ($c in $candidates) {
    if ($c -and (Test-Path $c)) { return $c }
  }
  Write-Host ((T 'err_tool_notfound') -f $Name) -ForegroundColor Red
  exit 2
}

$FFprobe = Find-Tool "ffprobe" $FFprobePath
$FFmpeg  = Find-Tool "ffmpeg"  $FFmpegPath

# --- 仕様定数 ---
# lada-ex CLI のフォルダ走査 (lada/cli/utils.py の _filter_video_files) は拡張子リストではなく、
# Python の mimetypes が video/* と判定するかで選別する。判定は OS 依存 (Windows はレジストリ併用、
# Linux は /etc/mime.types 併用) のため、ここには主要環境で video/* になる拡張子を列挙する。
# 単一ファイル指定は拡張子を見ずにそのまま処理される。
# (video_utils.py の is_video_file のリストはデータセット作成スクリプト専用で CLI は参照しない)
$LadaFolderExtensions = @(".asf", ".avi", ".m4v", ".mkv", ".mov", ".mp4", ".mpeg",
                          ".mpg", ".ts", ".m2ts", ".mts", ".wmv", ".webm", ".3gp")
# ディレクトリ走査時の対象 (上記 + mimetypes が video/* にしない一般的な動画拡張子)
$ScanExtensions = $LadaFolderExtensions + @(".flv", ".rmvb", ".vob")
# lada-ex が TorchCodec/NVDEC の対象にするコーデック (video_utils.py の NVDEC_SUPPORTED_CODECS)。
# これ以外は CPU デコードに落ちる (非対応コーデックで NVDEC を試みた際の segfault は 0.12.1-dev で回避済み)
$LadaHwCodecs = @("h264", "hevc", "av1", "vp9", "vp8", "mpeg2video", "mpeg4", "mjpeg")
# --- jasna の仕様 (バージョン別) ---
# 0.8.1 でメディア層が python_vali/PyNvVideoCodec → PyAV に変わり制約が大きく緩んだ一方、
# 奇数解像度という新しい致命傷が加わった。バージョン差は必ずこのテーブルに集約し、
# 判定本体にバージョン分岐の if を散らさないこと
$JasnaSpecs = @{
  "0.7.2" = @{
    # NVDEC でデコードできるコーデック
    HwCodecs      = @("h264", "hevc", "vp9", "av1")
    # NVDEC 必須でソフトウェアフォールバックが無いため処理不能 = FAIL
    CodecSeverity = "FAIL"
    CodecKey      = "codec_unsupported"
    CodecFixKey   = "jasna_reencode"
    # 対応色空間。これ以外は黙って BT.709 に読み替えられる (media/__init__.py:194)
    Colorspaces   = @("bt709", "smpte170m", "bt470bg", "bt601")
    MaxBitDepth   = 10
    # 0.7.2 には rgb_to_nv12.py が無く (rgb_to_p010.py のみ)、偶数解像度の要求は確認できない
    CheckOddDims  = $false
    NegPtsKey     = "neg_pts_jasna"
    # 0.7.2 には splice.py が無く --segments 自体が存在しない
    HasSegments   = $false
    # start_pts 欠落時に metadata.start_pts が None のまま GUI プレビューで演算され TypeError になる
    StartPtsTypeError = $true
    # 出力へ muxing するのは映像 1 本 + 音声のみ (字幕・データ・添付・チャプター・他の映像は失われる)
    KeepsExtraStreams = $false
    MultiVideoKey = "jasna_multi_video"
    # PTS/DTS の両方が無い音声パケットは破棄される
    AudioNoTsKey  = "jasna_audio_no_ts"
    # --segments の field_order ゲートで実フレームをサンプリングして再判定するか (0.12.1 以降)
    SegSampleFieldOrder = $false
    # --segments が CFR を要求するか (0.12.2 で撤廃)
    SegRequiresCfr = $true
    # start_pts より前のフレーム (途中 GOP カットの非表示の先頭) を全バックエンドで捨てるか (0.12.1 以降)
    DropsLeadIn   = $false
    # 映像の 1 フレーム以内の開始遅延を mp4 出力で落とすか。0.7.2 は ffmpeg サブプロセスで mkv に mux するため対象外
    ShortStartLost = $false
    # duration がストリームにもコンテナにも無いとメタデータ読み取りで KeyError になるか (0.12.4 で解消)
    DurationKeyError = $true
    # インターレース素材の WARN の文面。0.13.0 で --deinterlace (既定 off) が追加された
    InterlaceKey  = "jasna_interlace"
    # --segments が拒否する入力の長辺の上限 (入力コーデック別)。0.13.0 で追加。$null は制限なし
    SegMaxSide    = $null
    # color_space が未設定・未知のとき、一律 BT.709 ではなく解像度で BT.709 / BT.601 を選ぶか (0.13.1 以降)
    MatrixBySize  = $false
    # 4:2:0 の 8/10bit 以外を CPU デコードに固定するか (0.13.1 以降)
    NonNativeSoftware = $false
  }
  "0.8.1" = @{
    HwCodecs      = @("h264", "hevc", "vp9", "av1")
    # CPU デコードへ黙ってフォールバックする (video_decoder.py:243-257) ため低速化のみ = WARN
    CodecSeverity = "WARN"
    CodecKey      = "codec_slow"
    # 0.8.1 では処理自体は通るため、再エンコードは「必須の修復」ではなく「高速化の任意手段」
    CodecFixKey   = "reencode_speed"
    # BT.2020 に対応 (pipeline.py:515-526)
    Colorspaces   = @("bt709", "smpte170m", "bt470bg", "bt601", "bt2020nc", "bt2020_ncl")
    MaxBitDepth   = 10
    # rgb_to_nv12.py:70-71 が偶数解像度を要求し、エンコード開始後に ValueError で停止する
    CheckOddDims  = $true
    NegPtsKey     = "neg_pts_jasna_kept"
    HasSegments   = $true
    StartPtsTypeError = $true
    KeepsExtraStreams = $false
    MultiVideoKey = "jasna_multi_video"
    AudioNoTsKey  = "jasna_audio_no_ts"
    SegSampleFieldOrder = $false
    SegRequiresCfr = $true
    DropsLeadIn   = $false
    # 映像の start_time が 0 より大きく 1 フレーム以内だと、mp4 出力で映像だけが 0 秒開始になり音声が遅れる。
    # フレームの pts を元の時刻のまま NVENC (bf=4, b_ref_mode=middle) に渡し PyAV で mp4 に mux する構造は
    # 0.8.1 以降で共通 (movenc の edit list 計算による。実測は 0.12.1 の hevc/h264: 0.033s で発生、0.034s 以上は保持)
    ShortStartLost = $true
    DurationKeyError = $true
    InterlaceKey  = "jasna_interlace"
    SegMaxSide    = $null
    MatrixBySize  = $false
    NonNativeSoftware = $false
  }
}
# 0.9.1: 入力に関わる仕様は 0.8.1 と同一のため同じテーブルを共有する (v0.8.1..v0.9.1 のソース比較による)。
#   - デコーダは VALI(NVDEC) → PyAV hwaccel → ソフトウェアの多段フォールバックに戻ったが、
#     フォールバック自体は維持されているためコーデック制限は依然 WARN (低速化) で FAIL ではない
#   - 偶数解像度の要求 (rgb_to_yuv.py:155)、色空間の BT.709 読み替え、duration 欠落の KeyError、
#     start_pts 欠落の GUI TypeError、--segments のゲート (splice.py 無変更) はいずれも変わらず
#   - 新規の入力制約は無し (追加されたのは LUT/シャープ/シーン検出/fmp4 など処理側のオプション)
$JasnaSpecs["0.9.1"] = $JasnaSpecs["0.8.1"]
# 0.10.0: 入力の可否 (コーデック・解像度・色空間・--segments のゲート) は 0.8.1 と同一。変わったのは
# 出力のコンテナ構造の扱いのみ (1190cc8: video_encoder.py の _setup_source_streams)。
#   - 映像 1 本以外の全ストリームを出力へコピーする。コピー不能なもの (コーデックを持たない data、
#     mkv 以外への添付、出力コンテナ非対応の字幕) は警告ログのみでスキップ。チャプターも引き継ぐ
#   - 2 本目以降の映像も add_stream_from_template で未処理のままコピーされる
#   - 音声の「PTS/DTS 両方なしのパケットを破棄」が無くなり、そのまま mux される
# 0.8.1 のテーブルを共有参照しているため、書き換える前に必ず Clone する (しないと 0.8.1/0.9.1 も変わる)
$JasnaSpecs["0.10.0"] = $JasnaSpecs["0.8.1"].Clone()
$JasnaSpecs["0.10.0"].KeepsExtraStreams = $true
$JasnaSpecs["0.10.0"].MultiVideoKey = "jasna_multi_video_copied"
$JasnaSpecs["0.10.0"].AudioNoTsKey  = "jasna_audio_no_ts_muxed"
# 0.11.1: probe.py (旧 media/__init__.py) が start_pts = int(get('start_pts') or 0) になり、
# 欠落しても常に int になるため GUI プレビューの TypeError は起きない (5dc8dc0)。それ以外は 0.10.0 と同一
$JasnaSpecs["0.11.1"] = $JasnaSpecs["0.10.0"].Clone()
$JasnaSpecs["0.11.1"].StartPtsTypeError = $false
# 0.12.1: 入力の可否は 0.11.1 と同一。変わったのは次の 2 点のみ
#   - splice.py の validate_smart_render: field_order がインターレースでも、0/25/50/75% 地点で
#     各 8 フレームをデコードして interlaced_frame が全て偽なら通す (_sampled_frames_are_progressive)
#   - video_decoder.py の _shown_frames (05311c3e): pts < start_pts のフレームを全バックエンドで捨てる。
#     start_pts が 0 以上なら負 PTS のフレームは途中 GOP カットの非表示の先頭で、表示されるフレームは欠けない
$JasnaSpecs["0.12.1"] = $JasnaSpecs["0.11.1"].Clone()
$JasnaSpecs["0.12.1"].SegSampleFieldOrder = $true
$JasnaSpecs["0.12.1"].DropsLeadIn = $true
# 0.12.2: 入力の可否は 0.12.1 と同一。変わったのは --segments の CFR 要求の撤廃のみ (480cf6c8)。
# スマートレンダリングはソースのタイムスタンプを保持するため VFR でも成立し、フレーム数の計算も
# r_frame_rate から平均フレームレート (probe.py の mean_fps) に変わった
$JasnaSpecs["0.12.2"] = $JasnaSpecs["0.12.1"].Clone()
$JasnaSpecs["0.12.2"].SegRequiresCfr = $false
# 0.12.4: 入力の可否は 0.12.2 と同一 (0.12.3 も 0.12.2 と同一)。変わったのは duration 欠落の扱いのみ (4b5dd67b)。
# probe.py が duration をストリーム → コンテナの順で探し、どちらにも無ければ
# フレーム数 (nb_frames → OpenCV → ffprobe -count_packets) / 平均フレームレートで算出するため KeyError にならない
$JasnaSpecs["0.12.4"] = $JasnaSpecs["0.12.2"].Clone()
$JasnaSpecs["0.12.4"].DurationKeyError = $false
# 0.13.0: 通常経路の入力の可否は 0.12.4 と同一。変わったのは次の 2 点
#   - --deinterlace off|fast|double が追加された (e5298d14, 65d9b0bb)。既定は off (0b0f4cd6) なので WARN は維持し、
#     文面でオプションを案内する。jasna 側の検出は field_order ではなく実画像 (idet + コーミング判定) で、
#     高さ 1088 超は検査されない (probe.py の restoration_metadata)
#   - splice.py の validate_smart_render: 長辺が GPU エンコーダの上限 (encoder_settings.GPU_MAX_SIDE) を超える
#     入力を拒否する (b9f56c03, 6a7fa9d4)。CPU エンコーダ指定時は通るが範囲を切り出せず全体再エンコードになる
$JasnaSpecs["0.13.0"] = $JasnaSpecs["0.12.4"].Clone()
$JasnaSpecs["0.13.0"].InterlaceKey = "jasna_interlace_optin"
$JasnaSpecs["0.13.0"].SegMaxSide = @{ h264 = 4096; hevc = 8192; av1 = 8192 }
# 0.13.1: 入力の可否は 0.13.0 と同一。変わったのは次の 2 点
#   - probe.py の probed_color_space_name (de5d35a5, 3b901074): 未設定・未知の color_space を、幅 1280 以上または
#     高さ 577 以上なら BT.709、それ未満なら BT.601 として読む (0.13.0 以前は一律 BT.709)
#   - video_decoder.py の _decode_path (d26dca77): pix_fmt が NATIVE_420_FORMATS 以外ならソフトウェアデコードに
#     固定する (0.13.0 以前はハードウェアフレームを NV12 / P010 として読み、色化けや失敗があった)
$JasnaSpecs["0.13.1"] = $JasnaSpecs["0.13.0"].Clone()
$JasnaSpecs["0.13.1"].MatrixBySize = $true
$JasnaSpecs["0.13.1"].NonNativeSoftware = $true
$JasnaSpec = $JasnaSpecs[$JasnaVersion]

# jasna 0.10.0 以降で出力コンテナが対応しないとスキップされうるビットマップ字幕
# (テキスト字幕は mov_text / webvtt / ass へ変換されるため保持される)
$BitmapSubtitleCodecs = @("hdmv_pgs_subtitle", "dvd_subtitle", "dvb_subtitle", "xsub")

# jasna のフォルダ走査対象拡張子 (media_files.py:7-9)。単一ファイル指定時はこの検査を通らない
$JasnaScanExtensions = @(".mp4", ".mkv", ".avi", ".mov", ".wmv", ".flv", ".webm")
# 4:2:0 系の pix_fmt。これ以外は jasna 内部で 4:2:0 に間引かれる
$Chroma420PixFmts = @("yuv420p", "yuvj420p", "nv12", "nv21", "yuv420p10le", "p010le", "yuv420p12le")

# --- jasna --segments (スマートレンダリング) の厳格ゲート (splice.py) ---
$SegSmartCodecs  = @("h264", "hevc", "av1")                                             # :20
$SegOutputExts   = @(".mp4", ".mov", ".mkv")                                            # :21
$SegPixFmts      = @("yuv420p", "yuvj420p", "nv12", "yuv420p10le", "p010le")            # :114-119
$SegFieldOrders  = @("unknown", "progressive")                                          # :120-122
$SegH264Profiles = @("baseline", "constrained baseline", "main", "high")                # :22-27

# 0.13.1 がハードウェアデコードで読める pix_fmt (probe.py の NATIVE_420_FORMATS)
$JasnaNativePixFmts = @("yuv420p", "yuvj420p", "nv12", "yuv420p10le", "p010le")

# --- kukkiri の仕様 (0.18.0。ソース調査。0.15.5 から変わっていない項目は 0.15.4 で実測) ---
# バージョン切り替えは設けていない (アプリ内更新で旧版が残りにくい)。差分が出たら jasna と同じく
# バージョン別テーブルにし、判定本体に分岐を散らさないこと
$KukkiriSpec = @{
  Version       = "0.18.0"
  # GPU デコーダ (PyNvVideoCodec) が直接読めるコンテナ。ffprobe の format_name の要素で判定する
  # (video_io_gpu.py の GPU_READABLE_CONTAINERS)。これ以外は処理前に MP4 へ remux される
  Containers    = @("mp4", "mov")
  # 直接読める映像 (GPU_READABLE_PIX_FMTS)。これ以外は処理前に 8bit 4:2:0 の H.264 へ再エンコードされる
  PixFmts       = @{ h264 = @("yuv420p", "yuvj420p"); hevc = @("yuv420p", "yuvj420p", "yuv420p10le") }
  # mp4 出力へコピーできる音声 (MUXABLE_AUDIO)。1 本でも外れると全音声が AAC 192k になる
  AudioCodecs   = @("aac", "mp3", "ac3", "eac3")
  # H.264 エンコードの長辺の上限 (video_io.py の ENCODE_MAX_SIDE)。--vr 以外はここまで縮小される
  MaxSide       = 4096
  # フォルダ走査の対象拡張子 (cli.py の VIDEO_EXTS)。単一ファイル指定はこの検査を通らない
  ScanExtensions = @(".mp4", ".mkv", ".mov", ".avi", ".wmv", ".ts", ".m2ts", ".mpg", ".mpeg", ".m4v", ".webm", ".flv")
  # フォルダ走査で自身の出力として除外される名前 (cli.py の OUTPUT_TAG)
  OutputTag     = ".kukkiri"
  # mp4 出力に mov_text として残る字幕 (video_io.py の MP4_TEXT_SUBTITLES)。これ以外は .mkv 出力でのみ残る
  TextSubtitles = @("subrip", "srt", "ass", "ssa", "webvtt", "mov_text", "text")
  # 先頭の何パケットで非表示フレームを数えるか (video_io_gpu.py の LEAD_PACKETS)。2 つ以上で再エンコードになる
  LeadPackets   = 300
  # フレーム複製による時刻の補正 (video_io.py の frame_repeats) を諦める条件。宣言フレームレートがこの値
  # (STANDARD_FPS の最大 144 x 1.05) を超え、かつ補正後のフレーム数が元の 2 倍を超えるとき
  RepeatMaxFps  = 151.2
}

# --- 検査結果オブジェクト ---
function New-CheckResult([System.IO.FileInfo]$File) {
  [PSCustomObject]@{
    File     = $File
    MetaLine = ""
    Codec    = ""
    VideoStart  = $null  # 映像ストリームの start_time (秒)。zero_start の修復コマンドで使う
    FormatStart = 0.0    # コンテナの start_time (秒)。ffmpeg CLI はこれを差し引いて出力するため、差分だけを -output_ts_offset で補正する
    Findings = [System.Collections.Generic.List[object]]::new()  # Severity/Scope/Message/FixKey
    Failed   = $false   # ffprobe 自体が失敗 (メタデータ無し)
    ColorGuess = "bt709"       # タグなしのとき jasna が使う色行列 (bt709 / bt601)。color_tag の修復コマンドで使う
    KukkiriReencode = $false   # kukkiri が処理前に映像を再エンコードするか (CFR 化されるため打ち直しの判定が不要になる)
  }
}

function Add-Finding($Result, [string]$Severity, [string]$Scope, [string]$Message, [string]$FixKey = "") {
  $Result.Findings.Add([PSCustomObject]@{
    Severity = $Severity   # WARN / FAIL
    Scope    = $Scope      # all (全ツール) / common (lada + jasna) / lada / jasna / kukkiri
    Message  = $Message
    FixKey   = $FixKey
  })
}

# jasna 固有 finding の追加。Scope の綴り間違いを防ぎ、判定ブロックの行を短く保つ
function Add-JasnaFinding($Result, [string]$Severity, [string]$Message, [string]$FixKey = "") {
  Add-Finding $Result $Severity "jasna" $Message $FixKey
}

function Add-KukkiriFinding($Result, [string]$Severity, [string]$Message, [string]$FixKey = "") {
  Add-Finding $Result $Severity "kukkiri" $Message $FixKey
}

# --- ffprobe 実行ヘルパ (stderr をメッセージとして回収) ---
# PS5.1 は $ErrorActionPreference=Stop のまま native の stderr をリダイレクトすると
# 1 行目で NativeCommandError として停止する。関数ローカルで Continue に切り替え、
# 2>&1 で merge した上で ErrorRecord (stderr 行) と文字列 (stdout 行) に振り分ける
function Invoke-FFprobeJson([string[]]$ProbeArgs) {
  $ErrorActionPreference = "Continue"
  # ffprobe/ffmpeg は stdout/stderr を常に UTF-8 で出力する。一方 PowerShell は
  # native の出力を [Console]::OutputEncoding で復号するため、日本語 Windows 既定の
  # CP932 のままだと JSON 内の日本語タグ (artist 等) が壊れ ConvertFrom-Json が失敗する。
  # 取得の間だけ UTF-8 に切り替え、finally で必ず元に戻す (利用者のコンソール設定を汚さない)
  $prevEnc = [Console]::OutputEncoding
  try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $merged = & $FFprobe -v error -print_format json @ProbeArgs 2>&1
  } finally { [Console]::OutputEncoding = $prevEnc }
  $exitCode = $LASTEXITCODE
  $outLines = [System.Collections.Generic.List[string]]::new()
  $errLines = [System.Collections.Generic.List[string]]::new()
  foreach ($item in $merged) {
    if ($item -is [System.Management.Automation.ErrorRecord]) { $errLines.Add($item.Exception.Message) }
    else { $outLines.Add([string]$item) }
  }
  $stderr = ($errLines -join " / ").Trim()
  $jsonText = ($outLines -join "`n").Trim()
  if ($exitCode -ne 0 -or -not $jsonText) {
    return [PSCustomObject]@{ Ok = $false; Json = $null; Stderr = $stderr }
  }
  return [PSCustomObject]@{ Ok = $true; Json = ($jsonText | ConvertFrom-Json); Stderr = $stderr }
}

function ConvertFrom-Rational([string]$s) {
  # "30000/1001" → double。無効 (0/0 等) なら $null
  if (-not $s) { return $null }
  $parts = $s -split "/"
  if ($parts.Count -eq 2) {
    $num = [double]$parts[0]; $den = [double]$parts[1]
    if ($den -eq 0) { return $null }
    return $num / $den
  }
  try { return [double]$s } catch { return $null }
}

function Format-Duration([double]$Seconds) {
  if ($Seconds -le 0) { return "?" }
  return [TimeSpan]::FromSeconds($Seconds).ToString("h\:mm\:ss")
}

# =====================================================================
# ファイル 1 本の検査
# =====================================================================
function Test-VideoFile([System.IO.FileInfo]$File) {
  $r = New-CheckResult $File
  $p = $File.FullName

  # --- 存在・サイズ ---
  if ($File.Length -eq 0) {
    Add-Finding $r "FAIL" "all" (T 'file_zero')
    $r.Failed = $true
    return $r
  }

  # --- ffprobe メタデータ ---
  # -show_chapters は jasna がチャプターを黙って捨てる判定に使う。1 回のプローブで
  # profile / pix_fmt / bits_per_raw_sample / start_pts / field_order / color_trc も揃うため
  # 追加のプロセス起動は不要
  $probe = Invoke-FFprobeJson @("-show_format", "-show_streams", "-show_chapters", $p)
  if (-not $probe.Ok) {
    Add-Finding $r "FAIL" "all" ((T 'ffprobe_fail') -f $probe.Stderr) "remux"
    $r.Failed = $true
    return $r
  }
  $fmt = $probe.Json.format
  $vStream = $probe.Json.streams |
    Where-Object { $_.codec_type -eq "video" -and $_.disposition.attached_pic -ne 1 } |
    Select-Object -First 1
  $aStream = $probe.Json.streams | Where-Object { $_.codec_type -eq "audio" } | Select-Object -First 1

  if (-not $vStream) {
    Add-Finding $r "FAIL" "all" (T 'no_video_stream')
    $r.Failed = $true
    return $r
  }

  $codec    = $vStream.codec_name
  $r.Codec  = $codec
  $width    = [int]$vStream.width
  $height   = [int]$vStream.height
  $pixFmt   = if ($vStream.pix_fmt) { $vStream.pix_fmt } else { "?" }
  $fps      = ConvertFrom-Rational $vStream.r_frame_rate
  $avgFps   = ConvertFrom-Rational $vStream.avg_frame_rate
  $timeBase = $vStream.time_base
  $tbVal    = ConvertFrom-Rational $timeBase
  $duration = 0.0
  if ($vStream.duration -and "$($vStream.duration)" -ne "N/A") { $duration = [double]$vStream.duration }
  elseif ($fmt.duration -and "$($fmt.duration)" -ne "N/A")     { $duration = [double]$fmt.duration }
  $colorSpace = $vStream.color_space
  $colorRange = $vStream.color_range
  $fieldOrder = $vStream.field_order
  $startTime  = $null
  if ($null -ne $vStream.start_time -and $vStream.start_time -ne "N/A") { $startTime = [double]$vStream.start_time }
  $r.VideoStart = $startTime
  if ($null -ne $fmt.start_time -and "$($fmt.start_time)" -ne "N/A") { $r.FormatStart = [double]$fmt.start_time }

  # --- jasna 判定に使う追加メタデータ ---
  # ffprobe の JSON キーは color_transfer。color_trc は ffmpeg CLI 側のオプション名で JSON には出ない
  $colorTrc = $vStream.color_transfer
  # $profile は PowerShell の自動変数 ($PROFILE) と衝突するため別名にする
  $vProfile = $vStream.profile
  $startPts = $vStream.start_pts
  # ビット深度。bits_per_raw_sample が無いコンテナも多いので pix_fmt の接尾辞から補う
  $bitDepth = 8
  if ($vStream.bits_per_raw_sample -and "$($vStream.bits_per_raw_sample)" -ne "N/A") {
    $bitDepth = [int]$vStream.bits_per_raw_sample
  } elseif ($vStream.pix_fmt -and $vStream.pix_fmt -match '(\d+)(le|be)$') {
    $bitDepth = [int]$Matches[1]
  }
  # ストリーム構成。jasna 0.9.1 以前は映像 1 本 + 音声のみを muxing 対象にする (0.10.0 以降は全ストリームのコピーを試みる)
  $vCount   = @($probe.Json.streams | Where-Object { $_.codec_type -eq "video" -and $_.disposition.attached_pic -ne 1 }).Count
  $subCount = @($probe.Json.streams | Where-Object { $_.codec_type -eq "subtitle" }).Count
  $datCount = @($probe.Json.streams | Where-Object { $_.codec_type -eq "data" }).Count
  $attCount = @($probe.Json.streams | Where-Object { $_.codec_type -eq "attachment" }).Count
  # chapters プロパティ自体が無いとき @($null).Count は 1 になるため、存在確認を挟む
  $chpCount = 0
  if ($probe.Json.PSObject.Properties.Name -contains 'chapters') {
    $chpCount = @($probe.Json.chapters | Where-Object { $_ }).Count
  }

  $audioDesc = if ($aStream) { $aStream.codec_name } else { T 'audio_none' }
  $fpsDesc = if ($fps) { "{0:0.###}fps" -f $fps } else { T 'fps_unknown' }
  $audioLabel = T 'meta_audio_label'
  $r.MetaLine = "$($File.Extension.TrimStart('.')) / $codec / ${width}x${height} / $pixFmt / $fpsDesc / $(Format-Duration $duration) / ${audioLabel}: $audioDesc"

  # --- 基本メタデータの妥当性 ---
  if (-not $fps -or $fps -le 0) {
    Add-Finding $r "FAIL" "all" ((T 'fps_fail') -f $vStream.r_frame_rate) "remux"
  }
  # lada-ex は json_video_format['duration'] を直接参照するため、欠落は KeyError で停止 = FAIL。
  # jasna も 0.12.3 以前は同じ (common)。0.12.4 以降はパケット数から算出して処理するため lada-ex のみの FAIL
  if ($duration -le 0) {
    if ($JasnaSpec.DurationKeyError) {
      Add-Finding $r "FAIL" "common" (T 'duration_fail') "remux"
    } else {
      Add-Finding $r "FAIL" "lada" (T 'duration_fail_lada') "remux"
    }
  }
  if ($width -le 0 -or $height -le 0) {
    Add-Finding $r "FAIL" "all" (T 'resolution_fail')
  }

  # --- VFR 検出 ---
  if ($fps -and $avgFps -and $avgFps -gt 0) {
    $diff = [math]::Abs($fps - $avgFps) / $fps
    if ($diff -gt 0.01) {
      Add-Finding $r "WARN" "common" ((T 'vfr_detect') -f $fps, $avgFps) "vfr"
    }
  }

  # --- インターレース ---
  if ($fieldOrder -and $fieldOrder -notin @("progressive", "unknown")) {
    Add-Finding $r "WARN" "common" ((T 'interlace_detect') -f $fieldOrder) "interlace"
  }

  # --- lada-ex: 色レンジ ---
  # color_range 不明でも pix_fmt が yuv* なら lada-ex は限定レンジ (tv) と推定して TorchCodec で受理する
  # (is_safe_for_torchcodec の guess=tv 救済)。PyAV に落ちるのは yuvj* (フルレンジ推定) と
  # yuv でも yuvj でもない形式 (rgb/gray 等) のみ
  if ((-not $colorRange -or $colorRange -eq "unknown") -and
      ($pixFmt -match '^yuvj' -or $pixFmt -notmatch '^yuv')) {
    Add-Finding $r "WARN" "lada" ((T 'colorrange_unknown') -f $pixFmt) "range_tag"
  }

  # --- lada-ex: 拡張子 (フォルダ指定時のみ) ---
  # CLI は単一ファイル指定なら拡張子を見ない。フォルダ走査だけが mimetypes の video/* 判定で選別する
  if ($script:IsFolderScan -and $File.Extension.ToLower() -notin $LadaFolderExtensions) {
    Add-Finding $r "WARN" "lada" ((T 'lada_ext_folder') -f $File.Extension) "remux"
  }

  # --- lada-ex: コーデック ---
  # NVDEC_SUPPORTED_CODECS 外は TorchCodec を使えず PyAV の CPU デコードに落ちる (処理自体は通る)
  if ($codec -and $codec -notin $LadaHwCodecs) {
    Add-Finding $r "WARN" "lada" ((T 'lada_codec_slow') -f $codec, ($LadaHwCodecs -join "/")) "reencode_speed"
  }

  # =====================================================================
  # jasna 固有の判定 (バージョン差はすべて $JasnaSpec が吸収する)
  # =====================================================================
  $csList = $JasnaSpec.Colorspaces -join "/"

  # 色空間。対応外でも例外にはならず BT.709 (0.13.1 以降は解像度で BT.709 / BT.601) に読み替えられるため、
  # 実害は「処理不能」ではなく「色ずれ」= WARN
  if ($JasnaSpec.MatrixBySize -and $width -lt 1280 -and $height -le 576) { $r.ColorGuess = "bt601" }
  $guessName = if ($r.ColorGuess -eq "bt601") { "BT.601" } else { "BT.709" }
  $otherName = if ($r.ColorGuess -eq "bt601") { "BT.709" } else { "BT.601" }
  if (-not $colorSpace -or $colorSpace -eq "unknown") {
    $msg = if ($JasnaSpec.MatrixBySize) { (T 'colorspace_unset_sized') -f $guessName, $width, $height, $otherName } else { T 'colorspace_unset' }
    Add-JasnaFinding $r "WARN" $msg "color_tag"
  } elseif ($colorSpace -notin $JasnaSpec.Colorspaces) {
    $msg = if ($JasnaSpec.MatrixBySize) { (T 'colorspace_unsupported_sized') -f $colorSpace, $guessName, $csList } else { (T 'colorspace_unsupported') -f $colorSpace, $csList }
    Add-JasnaFinding $r "WARN" $msg "color_tag"
  }

  # コーデック。0.7.2 は NVDEC 必須で FAIL、0.8.1 は CPU フォールバックで WARN
  if ($codec -notin $JasnaSpec.HwCodecs) {
    Add-JasnaFinding $r $JasnaSpec.CodecSeverity `
      ((T $JasnaSpec.CodecKey) -f $codec, ($JasnaSpec.HwCodecs -join "/")) $JasnaSpec.CodecFixKey
  }

  # 奇数解像度 (0.8.1: rgb_to_nv12.py が偶数を要求。エンコード開始後に停止する)
  if ($JasnaSpec.CheckOddDims -and $width -gt 0 -and $height -gt 0 -and
      (($width % 2) -ne 0 -or ($height % 2) -ne 0)) {
    Add-JasnaFinding $r "FAIL" ((T 'jasna_odd_dims') -f $width, $height) "even_dims"
  }

  # start_pts 欠落 → GUI プレビューが TypeError (CLI は動く)。0.11.1 以降は 0 扱いで解消
  if ($JasnaSpec.StartPtsTypeError -and ($null -eq $startPts -or "$startPts" -eq "N/A")) {
    Add-JasnaFinding $r "WARN" (T 'jasna_start_pts_missing') "genpts"
  }

  # HDR。トーンマップされず転送特性が素通しされる
  if ($colorTrc -in @("smpte2084", "arib-std-b67")) {
    Add-JasnaFinding $r "WARN" ((T 'jasna_hdr') -f $colorTrc) "color_convert"
  }

  # インターレース。jasna 側でデインターレースされない (0.13.0 以降は --deinterlace で可能だが既定は off)
  if ($fieldOrder -and $fieldOrder -notin @("progressive", "unknown")) {
    Add-JasnaFinding $r "WARN" ((T $JasnaSpec.InterlaceKey) -f $fieldOrder) "interlace"
  }

  # クロマ / ビット深度。$pixFmt は "?" に既定されるため生の値を見る
  if ($vStream.pix_fmt) {
    if ($vStream.pix_fmt -notin $Chroma420PixFmts) {
      Add-JasnaFinding $r "WARN" ((T 'jasna_chroma') -f $vStream.pix_fmt) "pixfmt_420"
    }
    if ($bitDepth -gt $JasnaSpec.MaxBitDepth) {
      Add-JasnaFinding $r "WARN" `
        ((T 'jasna_bitdepth_reduced') -f $bitDepth, $vStream.pix_fmt, $JasnaSpec.MaxBitDepth) "pixfmt_420"
    }
    # 0.13.1 以降: 4:2:0 の 8/10bit 以外は CPU デコード。コーデック自体が対象外なら codec_slow で報告済み
    if ($JasnaSpec.NonNativeSoftware -and $codec -in $JasnaSpec.HwCodecs -and $vStream.pix_fmt -notin $JasnaNativePixFmts) {
      Add-JasnaFinding $r "WARN" ((T 'jasna_pixfmt_slow') -f $vStream.pix_fmt) "pixfmt_420"
    }
  }

  # 映像の開始遅延が 1 フレーム以内 (0 < start_time <= 1/fps)。jasna はフレームの pts を元の時刻のまま
  # NVENC に渡して PyAV で mp4 に mux するが、movenc は初期遅延を「dts<=0 のパケットの最小 cts」から
  # 計算するため、遅延が 1 フレーム以内だと edit list の空区間が作られず映像だけが 0 秒開始になる。
  # コピーされる音声は元の時刻のままなので、その分だけ音声が遅れる。音声が無ければ相対ずれは起きない。
  # B フレーム入り mp4 (先頭 dts<0) を ffmpeg 既定のまま mkv に remux すると全ストリームが +1 フレーム
  # 遅れて始まり、この条件にちょうど当たる (1.6.1 から修復コマンドは -avoid_negative_ts disabled で回避)
  if ($JasnaSpec.ShortStartLost -and $aStream -and $null -ne $startTime -and $startTime -gt 0) {
    $frameDur = 0.0
    if ($avgFps -gt 0) { $frameDur = 1.0 / $avgFps } elseif ($fps -gt 0) { $frameDur = 1.0 / $fps }
    # mkv の start_time は ms 単位に丸められるため 1.5 ms の余裕を持たせる
    if ($frameDur -gt 0 -and $startTime -le ($frameDur + 0.0015)) {
      Add-JasnaFinding $r "WARN" ((T 'jasna_short_start') -f $startTime, [math]::Round($startTime * 1000)) "zero_start"
    }
  }

  # 出力に引き継がれないストリーム
  $dropped = @()
  if ($JasnaSpec.KeepsExtraStreams) {
    # 0.10.0 以降: コピーを試み、できないものだけがスキップされる。mp4/mov のチャプター用テキスト
    # トラック (bin_data) はチャプターとして別途引き継がれるため除外する (is_mov_chapter_stream と同条件)
    $isMovSource = "$($fmt.format_name)" -match '(^|,)(mov|mp4|m4a|3gp|3g2|mj2)(,|$)'
    $lostData = @($probe.Json.streams | Where-Object {
      $_.codec_type -eq "data" -and -not (
        $isMovSource -and $chpCount -gt 0 -and
        "$($_.tags.handler_name)" -match '(?i)subtitle|chapter')
    }).Count
    $bitmapSubCount = @($probe.Json.streams | Where-Object {
      $_.codec_type -eq "subtitle" -and $_.codec_name -in $BitmapSubtitleCodecs }).Count
    if ($lostData -gt 0)       { $dropped += ((T 'jasna_stream_data_kept')       -f $lostData) }
    if ($attCount -gt 0)       { $dropped += ((T 'jasna_stream_attachment_kept') -f $attCount) }
    if ($bitmapSubCount -gt 0) { $dropped += ((T 'jasna_stream_bitmap_sub')      -f $bitmapSubCount) }
    $extraKey = 'jasna_extra_streams_kept'
  } else {
    if ($subCount -gt 0) { $dropped += ((T 'jasna_stream_subtitle')   -f $subCount) }
    if ($datCount -gt 0) { $dropped += ((T 'jasna_stream_data')       -f $datCount) }
    if ($attCount -gt 0) { $dropped += ((T 'jasna_stream_attachment') -f $attCount) }
    if ($chpCount -gt 0) { $dropped += ((T 'jasna_stream_chapter')    -f $chpCount) }
    $extraKey = 'jasna_extra_streams'
  }
  if ($dropped.Count -gt 0) {
    Add-JasnaFinding $r "WARN" ((T $extraKey) -f ($dropped -join " / "))
  }
  if ($vCount -gt 1) {
    Add-JasnaFinding $r "WARN" ((T $JasnaSpec.MultiVideoKey) -f $vCount)
  }

  # フォルダ走査時のみ: jasna 側の拡張子フィルタ。単一ファイル指定はこの検査を通らない
  if ($script:IsFolderScan -and $File.Extension.ToLower() -notin $JasnaScanExtensions) {
    Add-JasnaFinding $r "WARN" `
      ((T 'jasna_ext_folder') -f $File.Extension, ($JasnaScanExtensions -join " ")) "remux"
  }

  # --segments の厳格ゲート (opt-in。0.7.2 には --segments 自体が無いので不活性)
  if ($Segments -and $JasnaSpec.HasSegments) {
    Test-JasnaSegments $r $File $codec $vStream.pix_fmt $fieldOrder $vProfile $bitDepth $fps $avgFps $startTime $duration $width $height
  }

  # kukkiri 固有の判定。対象外のときは追加の ffprobe 起動を避けるため呼ばない
  if ("kukkiri" -in $Targets) {
    Test-KukkiriInput $r $File $probe.Json $vStream $aStream $codec $width $height $bitDepth `
      $fps $avgFps $fieldOrder $colorTrc $startTime $subCount $attCount $vCount $chpCount
  }

  # --- lada-ex: time_base ---
  if ($timeBase -eq "1/10000000") {
    Add-Finding $r "WARN" "lada" (T 'timebase_incompatible') "remux"
  }

  # --- 先頭パケット PTS ---
  $pkt = Invoke-FFprobeJson @("-select_streams", "v:0", "-show_packets", "-read_intervals", "%+#1", $p)
  $firstPts = $null
  if ($pkt.Ok -and $pkt.Json.packets -and $pkt.Json.packets.Count -gt 0) {
    $rawPts = $pkt.Json.packets[0].pts
    if ($null -eq $rawPts -or "$rawPts" -eq "N/A") {
      Add-Finding $r "FAIL" "common" (T 'first_pkt_no_pts') "genpts"
    } else {
      $firstPts = [long]$rawPts
    }
  } else {
    Add-Finding $r "FAIL" "all" (T 'first_pkt_unreadable') "remux"
  }

  if ($null -ne $firstPts -and $firstPts -lt 0) {
    $ptsSec = if ($tbVal) { "{0:0.###}s" -f ($firstPts * $tbVal) } else { "?" }
    if ($firstPts -lt -1000) {
      Add-Finding $r "WARN" "lada" ((T 'neg_pts_large') -f $firstPts, $ptsSec) "genpts"
    } else {
      Add-Finding $r "WARN" "lada" ((T 'neg_pts') -f $firstPts) "genpts"
    }
    # jasna の start_pts は stream.start_time (= ffprobe の start_pts)、無ければ 0 (probe.py)。
    # 0.12.1 以降はそれより前のフレームを捨てるため、start_pts が 0 以上なら負 PTS のフレームは
    # すべて途中 GOP カットの非表示の先頭に当たり、表示されるフレームは欠けない
    $jasnaStartPts = 0
    if ($null -ne $startPts -and "$startPts" -ne "N/A") { $jasnaStartPts = [long]$startPts }
    if (-not ($JasnaSpec.DropsLeadIn -and $jasnaStartPts -ge 0)) {
      Add-JasnaFinding $r "WARN" (T $JasnaSpec.NegPtsKey) "genpts"
    }
  }
  if ($null -ne $startTime -and $startTime -lt 0) {
    Add-Finding $r "WARN" "lada" ((T 'neg_start_time') -f $startTime) "genpts"
  }

  # --- standard: 全パケット PTS/DTS スキャン ---
  if ($Level -in @("standard", "full") -and -not $r.Failed) {
    Invoke-PacketScan $r $p $tbVal $duration $avgFps $fps
  }

  # --- standard: 音声パケットのタイムスタンプ検査 (jasna 対象時のみ) ---
  if ($Level -in @("standard", "full") -and -not $r.Failed -and
      "jasna" -in $Targets -and $aStream) {
    Invoke-AudioPacketScan $r $p
  }

  # --- full: 全フレームデコード検証 ---
  if ($Level -eq "full" -and -not $r.Failed) {
    Invoke-DecodeCheck $r $p
  }

  return $r
}

# =====================================================================
# kukkiri 固有の判定 (0.18.0)
# =====================================================================
# kukkiri は入力をほぼ拒否しない。GPU デコーダが直接読めない入力は gpu_readable_source が一時フォルダへ
# 自動変換し、PTS 無し・duration 無し・負 PTS の素材もそのまま通る (0.15.4 で実測)。途中 GOP カットの
# mp4/mov は 0.18.0 から再エンコードを経て処理される。
# そのため lada-ex / jasna 共通 (common) の時刻系の FAIL は kukkiri には当てはめず、ここでは
# 「黙って起きる変換・劣化・同期ずれ」を WARN として予告する
function Test-KukkiriInput($Result, $File, $ProbeJson, $VStream, $AStream, [string]$Codec,
                           [int]$Width, [int]$Height, [int]$BitDepth, $Fps, $AvgFps, [string]$FieldOrder,
                           [string]$ColorTrc, $StartTime, [int]$SubCount, [int]$AttCount, [int]$VCount, [int]$ChpCount) {
  $spec = $KukkiriSpec
  $rawPix = "$($VStream.pix_fmt)"
  $formatNames = "$($ProbeJson.format.format_name)" -split ","

  # --- 自動変換 (video_io_gpu.py の gpu_readable_source) ---
  $containerOk = [bool]($formatNames | Where-Object { $_ -in $spec.Containers })
  $videoOk = $spec.PixFmts.ContainsKey($Codec) -and $rawPix -in $spec.PixFmts[$Codec]
  # H.264 のフィールド符号化 (PAFF) は GPU デコーダが読めず再エンコードになる。kukkiri と同じく先頭 2 秒の
  # 「パケット数 > フレーム数 x 1.5」で判定する (_field_coded)。プログレッシブと分かっている素材は
  # 該当し得ないため、追加の ffprobe 起動を省く
  $fieldCoded = $false
  if ($videoOk -and $Codec -eq "h264" -and $FieldOrder -ne "progressive") {
    $fc = Invoke-FFprobeJson @("-select_streams", "v:0", "-read_intervals", "%+2", "-count_packets", "-count_frames",
                               "-show_entries", "stream=nb_read_packets,nb_read_frames", $File.FullName)
    if ($fc.Ok -and $fc.Json.streams -and $fc.Json.streams[0].nb_read_frames) {
      $fieldCoded = [int]$fc.Json.streams[0].nb_read_packets -gt 1.5 * [int]$fc.Json.streams[0].nb_read_frames
    }
  }
  # 音声。コピーできないコーデックが 1 本でもあると全トラックが AAC 192k に再エンコードされる
  $badAudio = @($ProbeJson.streams | Where-Object { $_.codec_type -eq "audio" -and $_.codec_name -notin $spec.AudioCodecs } |
                Select-Object -ExpandProperty codec_name -Unique)
  # 再エンコードせずに切り出した mp4/mov の、表示されない先頭フレーム (_unshown_lead。discard フラグ付きパケット)。
  # kukkiri が調べるのは変換が一切要らない入力だけなので、同じ条件のときだけ ffprobe を起動する
  $lead = 0
  if ($containerOk -and $videoOk -and -not $fieldCoded -and $badAudio.Count -eq 0) {
    $lp = Invoke-FFprobeJson @("-select_streams", "v:0", "-read_intervals", "%+#$($spec.LeadPackets)",
                               "-show_entries", "packet=flags", $File.FullName)
    if ($lp.Ok -and $lp.Json.packets) { $lead = @($lp.Json.packets | Where-Object { "$($_.flags)".Contains("D") }).Count }
  }
  $Result.KukkiriReencode = $fieldCoded -or -not $videoOk -or $lead -gt 1
  # 再エンコード先は H.264 (NVENC QP16 / 失敗時 libx264)。長辺が上限を超えるときだけ HEVC
  $encTo = if ([math]::Max($Width, $Height) -gt $spec.MaxSide) { "HEVC" } else { "H.264" }
  if ($fieldCoded) {
    Add-KukkiriFinding $Result "WARN" (T 'kukkiri_field_coded')
  } elseif ($lead -gt 1) {
    $leadDesc = if ($lead -ge $spec.LeadPackets) { "$lead+" } else { "$lead" }
    Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_unshown_lead') -f $leadDesc, $encTo)
  } elseif (-not $videoOk) {
    Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_reencode') -f $Codec, $(if ($rawPix) { $rawPix } else { "?" }), $encTo)
    # 奇数解像度は h264/hevc の 4:2:0 では表現できないため、必ずこの再エンコード経路で現れる
    if ($Width -gt 0 -and $Height -gt 0 -and (($Width % 2) -ne 0 -or ($Height % 2) -ne 0)) {
      Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_odd_dims') -f $Width, $Height)
    }
  } elseif (-not $containerOk) {
    Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_remux') -f $ProbeJson.format.format_name)
  }

  if ($badAudio.Count -gt 0) {
    Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_audio_reencode') -f ($badAudio -join "/"))
  }

  # --- 出力で失われるもの ---
  # 出力は常に 8bit 4:2:0 (NVENC へ 8bit RGB で渡す)。色行列とレンジは入力のタグに従って BT.709 の
  # 限定レンジへ正しく変換される (BT.601 / フルレンジの素材で実測) ため、色空間タグの判定は不要
  if ($rawPix -and $BitDepth -gt 8) {
    Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_bitdepth') -f $BitDepth, $rawPix)
  }
  if ($ColorTrc -in @("smpte2084", "arib-std-b67")) {
    Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_hdr') -f $ColorTrc) "color_convert"
  }
  # 残るのは映像 1 本・全音声・チャプター (実測) と字幕 (0.17.0 以降)。mp4 出力ではテキスト字幕だけが mov_text で
  # 残り、画像字幕と添付は .mkv 出力でのみ残る (添付は字幕があるときだけコピーされる。subtitle_options)。
  # mp4/mov のチャプター用テキストトラック (bin_data) はチャプターの実体なので失われるものに数えない
  $isMovSource = [bool]($formatNames | Where-Object { $_ -in @("mov", "mp4", "m4a", "3gp", "3g2", "mj2") })
  $lostData = @($ProbeJson.streams | Where-Object {
    $_.codec_type -eq "data" -and -not (
      $isMovSource -and $ChpCount -gt 0 -and "$($_.tags.handler_name)" -match '(?i)subtitle|chapter')
  }).Count
  $lostSubs = @($ProbeJson.streams | Where-Object { $_.codec_type -eq "subtitle" -and $_.codec_name -notin $spec.TextSubtitles }).Count
  $attKey = if ($SubCount -gt 0) { 'kukkiri_stream_attachment_mkv' } else { 'jasna_stream_attachment' }
  $lost = @()
  if ($lostSubs -gt 0) { $lost += ((T 'kukkiri_stream_subtitle_mkv') -f $lostSubs) }
  if ($lostData -gt 0) { $lost += ((T 'jasna_stream_data')       -f $lostData) }
  if ($AttCount -gt 0) { $lost += ((T $attKey)                   -f $AttCount) }
  if ($VCount -gt 1)   { $lost += ((T 'kukkiri_stream_video')    -f ($VCount - 1)) }
  if ($lost.Count -gt 0) {
    Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_streams_lost') -f ($lost -join " / "))
  }
  # 長辺 4096 超は --vr 以外で縮小される (remaster.py の _output_size。ソース調査のみで未実測)
  if ([math]::Max($Width, $Height) -gt $spec.MaxSide) {
    Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_max_side') -f $Width, $Height)
  }

  # --- 同期 ---
  # 映像は 0 秒から固定フレームレートで打ち直され、音声はコンテナの start_time を引いて置かれる (mux.py)。
  # 映像がコンテナの開始より遅く始まる素材は、その差だけ映像が早まる (0.1s / 0.5s の素材で実測)。
  # mp4 → mkv の remux で付く 23 ms 程度の遅延まで警告しないよう、1 フレームと 40 ms の大きい方を閾値にする
  if ($AStream -and $null -ne $StartTime) {
    $delay = [double]$StartTime - [double]$Result.FormatStart
    $frameDur = 0.0
    if ($AvgFps -gt 0) { $frameDur = 1.0 / $AvgFps } elseif ($Fps -gt 0) { $frameDur = 1.0 / $Fps }
    if ($delay -gt [math]::Max($frameDur, 0.04)) {
      Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_video_delay') -f $delay, [math]::Round($delay * 1000))
    }
  }
  # VFR。フレーム不足が 0.5 秒分を超えるとフレームの複製で補われ、同期は保たれる (frame_repeats。実測) ため
  # 警告しない。複製で補えない例外だけは全パケットの時刻が要るため Invoke-PacketScan で判定する

  # インターレース。デインターレース機能が無く、出力はプログレッシブとして符号化される (実測)
  if ($FieldOrder -and $FieldOrder -notin @("progressive", "unknown")) {
    Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_interlace') -f $FieldOrder) "interlace"
  }

  # --- フォルダ走査時のみ (cli.py の collect_videos) ---
  if ($script:IsFolderScan) {
    if ($File.Extension.ToLower() -notin $spec.ScanExtensions) {
      Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_ext_folder') -f $File.Extension, ($spec.ScanExtensions -join " "))
    } elseif ($File.BaseName.Contains($spec.OutputTag)) {
      Add-KukkiriFinding $Result "WARN" (T 'kukkiri_name_skipped')
    }
  }
}

# --- 全パケット PTS/DTS スキャン (standard / full) ---
function Invoke-PacketScan($Result, [string]$FilePath, $TimeBaseValue, [double]$Duration = 0, $AvgFps = $null, $Fps = $null) {
  $ErrorActionPreference = "Continue"  # PS5.1: stderr リダイレクトでの NativeCommandError 停止を防ぐ
  $lines = & $FFprobe -v error -select_streams v:0 -show_entries packet=pts,dts -of csv=p=0 $FilePath 2>$null
  if ($LASTEXITCODE -ne 0 -or -not $lines) {
    Add-Finding $Result "WARN" "common" (T 'pktscan_fail')
    return
  }

  $ptsList     = [System.Collections.Generic.List[long]]::new()
  $ptsSeen     = [System.Collections.Generic.HashSet[long]]::new()
  $missingPts  = 0
  $negativePts = 0
  $dupPts      = 0
  $dtsBackward = 0
  $prevDts     = [long]::MinValue

  foreach ($line in $lines) {
    if (-not $line) { continue }
    $parts = $line.Split(",")
    $ptsStr = $parts[0]
    $dtsStr = if ($parts.Count -gt 1) { $parts[1] } else { "N/A" }

    if ($ptsStr -eq "N/A" -or $ptsStr -eq "") {
      $missingPts++
    } else {
      $pts = [long]$ptsStr
      if ($pts -lt 0) { $negativePts++ }
      if (-not $ptsSeen.Add($pts)) { $dupPts++ }
      $ptsList.Add($pts)
    }
    if ($dtsStr -ne "N/A" -and $dtsStr -ne "") {
      $dts = [long]$dtsStr
      if ($dts -lt $prevDts) { $dtsBackward++ }
      $prevDts = $dts
    }
  }

  $total = $lines.Count
  if ($missingPts -gt 0) {
    Add-Finding $Result "FAIL" "common" ((T 'pktscan_missing_pts') -f $missingPts, $total) "genpts"
  }
  if ($negativePts -gt 1) {
    Add-Finding $Result "WARN" "common" ((T 'pktscan_neg_pts') -f $negativePts) "genpts"
  }
  if ($dupPts -gt 0) {
    Add-Finding $Result "FAIL" "common" ((T 'pktscan_dup_pts') -f $dupPts) "genpts"
  }
  if ($dtsBackward -gt 0) {
    Add-Finding $Result "FAIL" "common" ((T 'pktscan_dts_backward') -f $dtsBackward) "genpts"
  }

  # ソート後 PTS の異常ギャップ (VFR の大穴 = lada-ex の AV 同期ずれ原因)
  if ($ptsList.Count -ge 10 -and $TimeBaseValue) {
    $ptsList.Sort()
    $deltas = [long[]]::new($ptsList.Count - 1)
    for ($i = 1; $i -lt $ptsList.Count; $i++) { $deltas[$i - 1] = $ptsList[$i] - $ptsList[$i - 1] }
    $sortedDeltas = [long[]]$deltas.Clone()
    [Array]::Sort($sortedDeltas)
    $median = $sortedDeltas[[int]($sortedDeltas.Count / 2)]
    if ($median -gt 0) {
      $thresholdTicks = [math]::Max(4 * $median, [long](0.5 / $TimeBaseValue))
      $gapCount = 0; [long]$maxGap = 0
      foreach ($d in $deltas) {
        if ($d -gt $thresholdTicks) {
          $gapCount++
          if ($d -gt $maxGap) { $maxGap = $d }
        }
      }
      if ($gapCount -gt 0) {
        Add-Finding $Result "WARN" "lada" ((T 'pktscan_gap') -f $gapCount, ($maxGap * $TimeBaseValue)) "vfr"
      }
    }
  }

  # kukkiri: 宣言フレームレートが極端に高い VFR だけは複製で補えず、平均フレームレートで打ち直される
  # (remaster.py の stream_rate)。フレーム間隔が均一なら (_cadence_fps) 宣言値の誤りが直るだけなので対象外。
  # 処理前に再エンコードされる入力は CFR 化されるため該当しない
  if ("kukkiri" -in $Targets -and -not $Result.KukkiriReencode -and $TimeBaseValue -and $Fps -and
      $Fps -gt $KukkiriSpec.RepeatMaxFps -and $ptsSeen.Count -ge 2) {
    $times = [long[]]@($ptsSeen)
    [Array]::Sort($times)
    $span = ($times[-1] - $times[0]) * $TimeBaseValue
    if ($span * $Fps + 1 -gt 2 * $ptsList.Count) {
      $rate = ($times.Count - 1) / $span
      $off = 0.0
      for ($i = 0; $i -lt $times.Count; $i++) {
        $d = [math]::Abs(($times[$i] - $times[0]) * $TimeBaseValue - $i / $rate)
        if ($d -gt $off) { $off = $d }
      }
      if ($off -gt [math]::Max(0.1, 2 / $rate)) {
        Add-KukkiriFinding $Result "WARN" ((T 'kukkiri_fps_restamp') -f $Fps, $rate) "vfr"
      }
    }
  }

  # lada-ex のヘッダ FPS 検証 (get_video_meta_data): パケット数 / duration を実測 FPS とし、avg_frame_rate と
  # 0.05 以上ずれると実測値で上書きする。実測が 120fps 超かつヘッダが 120 以下なら duration 破損とみなし
  # パケット数 / ヘッダ FPS で duration を再計算する (いずれも処理は止まらない = 情報的 WARN)
  if ($Duration -gt 0 -and $AvgFps -and $AvgFps -gt 0 -and $total -gt 0) {
    $realFps = $total / $Duration
    if ([math]::Abs($realFps - $AvgFps) -gt 0.05) {
      if ($realFps -gt 120 -and $AvgFps -le 120) {
        Add-Finding $Result "WARN" "lada" ((T 'pktscan_duration_corrupt') -f $total, $Duration, $AvgFps, ($total / $AvgFps)) "remux"
      } else {
        Add-Finding $Result "WARN" "lada" ((T 'pktscan_fps_mismatch') -f $AvgFps, $realFps) "vfr"
      }
    }
  }
}

# --- 全フレームデコード検証 (full) ---
function Invoke-DecodeCheck($Result, [string]$FilePath) {
  $ErrorActionPreference = "Continue"  # PS5.1: stderr リダイレクトでの NativeCommandError 停止を防ぐ
  # ffmpeg のエラーメッセージにはファイル名 (日本語) が含まれ得るため UTF-8 で復号する
  $prevEnc = [Console]::OutputEncoding
  try {
    [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    $merged = & $FFmpeg -nostdin -v error -i $FilePath -map 0:v:0 -f null - 2>&1
  } finally { [Console]::OutputEncoding = $prevEnc }
  $errors = [System.Collections.Generic.List[string]]::new()
  foreach ($item in $merged) {
    if ($item -is [System.Management.Automation.ErrorRecord] -and $item.Exception.Message.Trim()) {
      $errors.Add($item.Exception.Message)
    }
  }
  if ($errors.Count -gt 0) {
    $sample = ($errors | Select-Object -First 3) -join " / "
    Add-Finding $Result "FAIL" "all" ((T 'decode_error') -f $errors.Count, $sample) "reencode_broken"
  }
}

# --- 音声パケットのタイムスタンプ検査 (standard / full、jasna 対象時のみ) ---
# jasna 0.9.1 以前は pts/dts の双方が無い音声パケットを黙って破棄する (video_encoder.py:609-611)。
# 0.10.0 以降は破棄せずタイムスタンプ未設定のまま mux する (メッセージは $JasnaSpec.AudioNoTsKey で切り替え)
function Invoke-AudioPacketScan($Result, [string]$FilePath) {
  $ErrorActionPreference = "Continue"  # PS5.1: stderr リダイレクトでの NativeCommandError 停止を防ぐ
  $lines = & $FFprobe -v error -select_streams a:0 -show_entries packet=pts,dts -of csv=p=0 $FilePath 2>$null
  # 音声トラックが読めないケースは映像側のスキャンとコンテナ判定で既にカバーされる。
  # ここで別の finding を足しても情報が増えないため無言で戻る
  if ($LASTEXITCODE -ne 0 -or -not $lines) { return }
  $noTs = 0
  foreach ($line in $lines) {
    if (-not $line) { continue }
    $parts = $line.Split(",")
    $ptsStr = $parts[0]
    $dtsStr = if ($parts.Count -gt 1) { $parts[1] } else { "N/A" }
    if (($ptsStr -eq "N/A" -or $ptsStr -eq "") -and ($dtsStr -eq "N/A" -or $dtsStr -eq "")) { $noTs++ }
  }
  if ($noTs -gt 0) {
    Add-JasnaFinding $Result "WARN" ((T $JasnaSpec.AudioNoTsKey) -f $noTs) "genpts"
  }
}

# --- jasna --segments (スマートレンダリング) の厳格ゲート (splice.py) ---
# 通常経路よりも条件が厳しく、外れるとフル再エンコードに落ちるのではなく処理が拒否される。
# 判定は抽出済みメタデータで行う。ffprobe を追加で呼ぶのは 0.12.1 以降で field_order が
# インターレースのときの実フレームのサンプリングのみ
function Test-JasnaSegments($Result, $File, [string]$Codec, [string]$PixFmt,
                            [string]$FieldOrder, [string]$VProfile, [int]$BitDepth, $Fps, $AvgFps,
                            $StartTime, [double]$Duration, [int]$Width = 0, [int]$Height = 0) {
  if ($Codec -notin $SegSmartCodecs) {
    Add-JasnaFinding $Result "FAIL" ((T 'seg_codec') -f $Codec, ($SegSmartCodecs -join "/")) "jasna_reencode"
  }
  if ($PixFmt -and $PixFmt -notin $SegPixFmts) {
    Add-JasnaFinding $Result "FAIL" ((T 'seg_pixfmt') -f $PixFmt, ($SegPixFmts -join "/")) "pixfmt_420"
  }
  if ($FieldOrder -and $FieldOrder -notin $SegFieldOrders) {
    if (-not $JasnaSpec.SegSampleFieldOrder) {
      Add-JasnaFinding $Result "FAIL" ((T 'seg_field_order') -f $FieldOrder) "interlace"
    } else {
      # コンテナのフラグだけがインターレースでも、実フレームがプログレッシブなら jasna は通す
      $sampled = Test-SampledInterlace $File.FullName $StartTime $Duration
      if ($null -eq $sampled) {
        Add-JasnaFinding $Result "FAIL" ((T 'seg_field_order_nosample') -f $FieldOrder) "interlace"
      } elseif ($sampled) {
        Add-JasnaFinding $Result "FAIL" ((T 'seg_field_order_sampled') -f $FieldOrder) "interlace"
      }
    }
  }
  if ($Codec -eq "h264") {
    if ($BitDepth -gt 8) {
      Add-JasnaFinding $Result "FAIL" (T 'seg_h264_10bit') "pixfmt_420"
    }
    # ffprobe は "High" / "Constrained Baseline" と返すため小文字化して比較する
    if ($VProfile -and $VProfile.ToLower() -notin $SegH264Profiles) {
      Add-JasnaFinding $Result "FAIL" ((T 'seg_h264_profile') -f $VProfile, ($SegH264Profiles -join "/")) "jasna_reencode"
    }
  }
  # 0.13.0 以降: 長辺が GPU エンコーダの上限を超えると拒否される (GPU エンコーダ前提。ベンダーは問わない)
  if ($JasnaSpec.SegMaxSide -and $JasnaSpec.SegMaxSide.ContainsKey($Codec)) {
    $maxSide = $JasnaSpec.SegMaxSide[$Codec]
    if ([math]::Max($Width, $Height) -gt $maxSide) {
      Add-JasnaFinding $Result "FAIL" ((T 'seg_max_side') -f $Codec, $maxSide, $Width, $Height)
    }
  }
  # 0.12.1 以前は CFR 必須。共通の VFR 検出 (1%) より厳しい 0.1% なので両方出ることがある
  if ($JasnaSpec.SegRequiresCfr -and $Fps -and $Fps -gt 0 -and $AvgFps -and $AvgFps -gt 0) {
    $devPct = [math]::Abs($Fps - $AvgFps) / $Fps * 100
    if ($devPct -gt 0.1) {
      Add-JasnaFinding $Result "FAIL" ((T 'seg_vfr') -f $devPct) "vfr"
    }
  }
  if ($File.Extension.ToLower() -notin $SegOutputExts) {
    Add-JasnaFinding $Result "WARN" ((T 'seg_ext') -f ($SegOutputExts -join "/"), $File.Extension)
  }
}

# jasna 0.12.1 の _sampled_frames_are_progressive (splice.py) の再現。開始位置 + duration の
# 0/25/50/75% 地点へシーク (直前のキーフレームから) して各 8 パケット分をデコードし、
# interlaced_frame が 1 のフレームがあれば $true、全てプログレッシブなら $false、取得失敗は $null
function Test-SampledInterlace([string]$FilePath, $StartTime, [double]$Duration) {
  $origin = if ($null -ne $StartTime) { [double]$StartTime } else { 0.0 }
  $inv = [System.Globalization.CultureInfo]::InvariantCulture
  $intervals = foreach ($fraction in @(0.0, 0.25, 0.5, 0.75)) {
    [string]::Format($inv, "{0:0.######}%+#8", $origin + $Duration * $fraction)
  }
  $res = Invoke-FFprobeJson @("-select_streams", "v:0", "-show_frames", "-show_entries", "frame=interlaced_frame",
                              "-read_intervals", ($intervals -join ","), $FilePath)
  if (-not $res.Ok -or -not $res.Json.frames -or $res.Json.frames.Count -eq 0) { return $null }
  return [bool]($res.Json.frames | Where-Object { [int]$_.interlaced_frame -eq 1 } | Select-Object -First 1)
}

# =====================================================================
# 修復コマンドの提示
# =====================================================================
function Get-FixSuggestion([string]$FixKey, $Result) {
  $p = $Result.File.FullName
  $stem = Join-Path $Result.File.DirectoryName $Result.File.BaseName
  switch ($FixKey) {
    "genpts" { (T 'fix_genpts') -f $p, $stem }
    "remux"  { (T 'fix_remux')  -f $p, $stem }
    "zero_start" {
      # ffmpeg CLI は入力コンテナの start_time を差し引いて出力するため、映像がそれより遅く始まる分だけ
      # -output_ts_offset で前にずらす (映像とコンテナの開始が同じなら不要)
      $shift = 0.0
      if ($null -ne $Result.VideoStart) { $shift = [double]$Result.VideoStart - [double]$Result.FormatStart }
      $offs = ''
      if ($shift -gt 0.0005) {
        $offs = [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, " -output_ts_offset -{0:0.###}", $shift)
      }
      (T 'fix_zero_start') -f $p, $stem, $offs
    }
    "jasna_reencode" {
      $deint = if ($Result.Findings | Where-Object { $_.FixKey -eq "interlace" }) { ' -vf bwdif' } else { '' }
      (T 'fix_jasna_reencode') -f $p, $stem, $deint
    }
    "reencode_speed" {
      $deint = if ($Result.Findings | Where-Object { $_.FixKey -eq "interlace" }) { ' -vf bwdif' } else { '' }
      (T 'fix_reencode_speed') -f $p, $stem, $deint
    }
    "color_convert" { (T 'fix_color_convert') -f $p, $stem }
    "color_tag" {
      # 既定のコマンドは jasna の推定と同じ側のタグを書く (推定が正しい素材で実行しても色が変わらない)。逆側は注記
      $tag709 = @("BT.709", "colour_primaries=1:transfer_characteristics=1:matrix_coefficients=1",
                  "-colorspace bt709 -color_primaries bt709 -color_trc bt709")
      $tag601 = @("BT.601", "colour_primaries=6:transfer_characteristics=6:matrix_coefficients=6",
                  "-colorspace smpte170m -color_primaries smpte170m -color_trc smpte170m")
      if ($Result.ColorGuess -eq "bt601") { $main = $tag601; $alt = $tag709 } else { $main = $tag709; $alt = $tag601 }
      if ($Result.Codec -notin @("h264", "hevc")) {
        (T 'fix_color_tag_reencode') -f $p, $stem, $Result.Codec, $main[0], $main[2], $alt[0], $alt[2]
      } elseif ($JasnaSpec.MatrixBySize) {
        (T 'fix_color_tag_meta_sized') -f $p, $stem, "$($Result.Codec)_metadata", $main[0], $main[1], $alt[0], $alt[1]
      } else {
        (T 'fix_color_tag_meta') -f $p, $stem, "$($Result.Codec)_metadata"
      }
    }
    "range_tag" {
      if ($Result.Codec -in @("h264", "hevc")) {
        $bsf = "$($Result.Codec)_metadata"
        (T 'fix_range_tag_meta') -f $p, $stem, $bsf
      } else {
        (T 'fix_range_tag_reencode') -f $p, $stem, $Result.Codec
      }
    }
    "vfr"             { (T 'fix_vfr')             -f $p, $stem }
    "interlace"       { (T 'fix_interlace')       -f $p, $stem }
    "reencode_broken" { (T 'fix_reencode_broken') -f $p, $stem }
    "even_dims"       { (T 'fix_even_dims')       -f $p, $stem }
    "pixfmt_420"      { (T 'fix_pixfmt_420')      -f $p, $stem }
    default { $null }
  }
}

# =====================================================================
# レポート出力
# =====================================================================
# 判定はロジック用の正準値 (OK / WARN / FAIL) を返す。表示は Get-VerdictLabel で言語別に写像する
function Get-Verdict($Result, [string]$ToolScope) {
  # common は lada-ex / jasna の両方に当てはまる finding で、kukkiri には当てはまらない
  $scopes = if ($ToolScope -eq "kukkiri") { @("all", "kukkiri") } else { @("all", "common", $ToolScope) }
  $relevant = $Result.Findings | Where-Object { $_.Scope -in $scopes }
  if ($relevant | Where-Object { $_.Severity -eq "FAIL" }) { return "FAIL" }
  if ($relevant | Where-Object { $_.Severity -eq "WARN" }) { return "WARN" }
  return "OK"
}

function Get-VerdictColor([string]$Verdict) {
  switch ($Verdict) { "FAIL" { "Red" } "WARN" { "Yellow" } default { "Green" } }
}

# jasna 仕様バージョン行に付ける --segments 注記。コンソールと修復スクリプトで共用する
function Get-SegmentsNote() {
  if ($Segments -and $JasnaSpec.HasSegments) { return T 'segments_suffix' }
  return ""
}

function Get-VerdictLabel([string]$Verdict) {
  switch ($Verdict) { "FAIL" { T 'verdict_fail' } "WARN" { T 'verdict_warn' } default { T 'verdict_ok' } }
}

# 対象ツール ($Target) に関係する findings の FixKey を重複排除して返す。
# コンソール表示 (Write-FileReport) と修復スクリプト出力 (Write-FixScriptFile) で
# 同じ対象を提示するため、両者でこの関数を共用する。
function Get-RelevantFixKeys($Result) {
  $scopes = Get-RelevantScopes
  $Result.Findings |
    Where-Object { $_.FixKey -and $_.Scope -in $scopes } |
    Select-Object -ExpandProperty FixKey -Unique
}

# 対象ツール ($Targets) に関係する Scope の一覧。対処コマンドと終了コードの絞り込みで共用する
function Get-RelevantScopes() {
  $scopes = @("all") + $Targets
  if ("lada" -in $Targets -or "jasna" -in $Targets) { $scopes += "common" }
  return $scopes
}

# =====================================================================
# 検査結果ログ (-LogFile)
# =====================================================================
# 表示は Write-Host (情報ストリーム) で行っているため、cmd の > や PowerShell の
# パイプではファイルに残せない。ここでコンソールとログの二重出力を担い、
# ウィンドウを閉じた後でも結果を読み返せるようにする。
#   -LogFile <パス> : 実行全体を 1 ファイルにまとめる
#   -LogFile auto   : 動画ごとに <動画名>.check.txt を隣に置く
#                     (動画と完全同名の .txt は既存の字幕/メモを壊しうるため .check.txt にする)
$script:LogMode    = "none"    # none / single / auto
$script:LogPath    = $null     # single モードの出力先 (フルパス)
$script:LogBuffer  = [System.Collections.Generic.List[string]]::new()
$script:LogPending = ""        # -NoNewline で書かれた行の組み立て途中バッファ
$script:LogStarted = $false    # single モードで初回書き込み済みか (2 回目以降は追記)
$script:LogCount   = 0         # auto モードで書き出したファイル数

if ($LogFile) {
  if ($LogFile -eq "auto") {
    $script:LogMode = "auto"
  } else {
    $script:LogMode = "single"
    $script:LogPath = if ([System.IO.Path]::IsPathRooted($LogFile)) { $LogFile }
                      else { Join-Path (Get-Location).Path $LogFile }
  }
}

# コンソールへ出しつつ、ログ有効時は同じ内容を色なしでバッファに積む。
# 表示とログを別々に組み立てると内容がずれるため、出力は必ずこの関数を通す
function Write-Out([string]$Text = "", [string]$Color, [switch]$NoNewline) {
  if ($Color) { Write-Host $Text -ForegroundColor $Color -NoNewline:$NoNewline }
  else        { Write-Host $Text -NoNewline:$NoNewline }

  if ($script:LogMode -eq "none") { return }
  if ($NoNewline) { $script:LogPending += $Text }
  else {
    $script:LogBuffer.Add($script:LogPending + $Text)
    $script:LogPending = ""
  }
}

# ログにだけ載せる行 (ヘッダなど、コンソールには出さないもの)
function Add-LogLine([string]$Text = "") {
  if ($script:LogMode -eq "none") { return }
  $script:LogBuffer.Add($Text)
}

# 検査条件のヘッダ。single モードは実行の先頭に 1 回、auto モードは各ファイルの先頭に付ける
function Add-LogHeader([string]$TargetPath) {
  Add-LogLine ((T 'log_header') -f $ToolVersion, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
  if ($TargetPath) { Add-LogLine ((T 'log_path') -f $TargetPath) }
  if ($script:LogMode -eq "auto") {
    Add-LogLine ((T 'log_cond') -f $Target, $Level)
    if ("jasna" -in $Targets) {
      Add-LogLine ((T 'scan_jasna_spec') -f $JasnaVersion, (Get-SegmentsNote))
    }
    if ("kukkiri" -in $Targets) {
      Add-LogLine ((T 'scan_kukkiri_spec') -f $KukkiriSpec.Version)
    }
  }
}

# バッファをファイルへ書き出してクリアする。
# single モードは 1 ファイル検査するごとに追記する (フォルダ × -Level full は長時間かかるため、
# 途中で中断・クローズされてもそこまでの結果が残るようにする)。
# -Overwrite は auto モード用 (毎回別のファイルを新規作成する)。
# 日本語を含むため -FixScript と同じく UTF-8 BOM 付きで保存する。
function Save-LogBuffer([string]$OutPath, [switch]$Overwrite) {
  if ($script:LogPending) {
    $script:LogBuffer.Add($script:LogPending)
    $script:LogPending = ""
  }
  if ($script:LogBuffer.Count -eq 0) { return }

  $content = ($script:LogBuffer -join "`r`n") + "`r`n"
  $enc = New-Object System.Text.UTF8Encoding($true)
  try {
    if ($Overwrite -or -not $script:LogStarted) {
      [System.IO.File]::WriteAllText($OutPath, $content, $enc)
      $script:LogStarted = $true
    } else {
      [System.IO.File]::AppendAllText($OutPath, $content, $enc)
    }
  } catch {
    # 書き込み権限が無い / 読み取り専用メディア等。検査自体は続行させ、警告を出してログを止める
    Write-Host ((T 'log_err') -f $_.Exception.Message) -ForegroundColor Yellow
    $script:LogBuffer.Clear()
    $script:LogMode = "none"
    return
  }
  $script:LogBuffer.Clear()
}

function Write-FileReport($Result) {
  Write-Out ""
  Write-Out "=== $($Result.File.Name) ===" Cyan
  if ($Result.MetaLine) {
    Write-Out "  $(T 'label_metadata'): $($Result.MetaLine)"
  }

  if ($Result.Findings.Count -eq 0) {
    Write-Out "  [OK]   $(T 'no_problems')" Green
  } else {
    foreach ($f in $Result.Findings) {
      $tag = if ($f.Severity -eq "FAIL") { "[FAIL]" } else { "[WARN]" }
      $color = if ($f.Severity -eq "FAIL") { "Red" } else { "Yellow" }
      # jasna はバージョンで判定基準が変わるため、スコープラベルにバージョンを載せる
      # common (lada-ex / jasna 共通) は kukkiri には当てはまらないため、kukkiri が対象のときだけ明示する
      $scopeLabel = switch ($f.Scope) {
        "lada"    { T 'scope_lada' }
        "jasna"   { (T 'scope_jasna') -f $JasnaVersion }
        "kukkiri" { T 'scope_kukkiri' }
        "common"  { if ("kukkiri" -in $Targets) { T 'scope_lada_jasna' } else { "" } }
        default   { "" }
      }
      Write-Out "  $tag $scopeLabel$($f.Message)" $color
    }
  }

  # 判定行
  $verdictParts = @()
  if ("lada" -in $Targets)    { $verdictParts += "$(T 'label_lada') → $(Get-VerdictLabel (Get-Verdict $Result 'lada'))" }
  if ("jasna" -in $Targets)   { $verdictParts += "$((T 'label_jasna') -f $JasnaVersion) → $(Get-VerdictLabel (Get-Verdict $Result 'jasna'))" }
  if ("kukkiri" -in $Targets) { $verdictParts += "$(T 'label_kukkiri') → $(Get-VerdictLabel (Get-Verdict $Result 'kukkiri'))" }
  Write-Out "  $(T 'label_verdict'): $($verdictParts -join ' / ')" White

  # 対処コマンド (対象ツールに関係する findings の FixKey を重複排除して提示)
  $fixKeys = Get-RelevantFixKeys $Result
  if ($fixKeys) {
    Write-Out ""
    Write-Out "  $(T 'label_fixes')" Magenta
    foreach ($key in $fixKeys) {
      $text = Get-FixSuggestion $key $Result
      if ($text) {
        foreach ($line in ($text -split "`n")) { Write-Out "  $line" }
      }
    }
  }
}

# =====================================================================
# 修復スクリプトの書き出し (-FixScript)
# =====================================================================
# コンソールに出る対処コマンドを、後で PowerShell から一括実行できる 1 つのファイルに集約する。
# ffmpeg の行はそのまま実行可能な行として、説明 (例: [PTS 異常] ...) や注記 (※ / Note: ...) は
# # コメントとして書き出す。出力先が .ps1 ならそのまま実行、コピペでの利用も可能。
# 日本語コメントを含むため、PS5.1 で実行/編集しても壊れないよう UTF-8 BOM 付きで保存する。
function Write-FixScriptFile($Results, [string]$OutPath) {
  $full = if ([System.IO.Path]::IsPathRooted($OutPath)) { $OutPath }
          else { Join-Path (Get-Location).Path $OutPath }

  $sb = [System.Collections.Generic.List[string]]::new()
  $sb.Add((T 'fixscript_h1'))
  $sb.Add(((T 'fixscript_h2') -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Target, $Level))
  if ("jasna" -in $Targets) {
    $sb.Add(((T 'fixscript_h2b') -f $JasnaVersion, (Get-SegmentsNote)))
  }
  if ("kukkiri" -in $Targets) {
    $sb.Add(((T 'fixscript_h2c') -f $KukkiriSpec.Version))
  }
  $sb.Add((T 'fixscript_h3'))
  $sb.Add((T 'fixscript_h4'))
  $sb.Add("")

  $count = 0
  foreach ($res in $Results) {
    $fixKeys = Get-RelevantFixKeys $res
    if (-not $fixKeys) { continue }
    $count++
    $sb.Add("# ============================================================")
    $sb.Add("# $($res.File.Name)")
    if ($res.MetaLine) { $sb.Add("#   $($res.MetaLine)") }
    $sb.Add("# ============================================================")
    foreach ($key in $fixKeys) {
      $text = Get-FixSuggestion $key $res
      if (-not $text) { continue }
      foreach ($line in ($text -split "`n")) {
        $t = $line.Trim()
        if (-not $t) { continue }
        if ($t -like "ffmpeg *") { $sb.Add($t) }
        else { $sb.Add("# $t") }
      }
      $sb.Add("")
    }
  }

  if ($count -eq 0) {
    $sb.Add((T 'fixscript_none'))
  }

  $content = ($sb -join "`r`n") + "`r`n"
  $enc = New-Object System.Text.UTF8Encoding($true)  # BOM 付き
  [System.IO.File]::WriteAllText($full, $content, $enc)
  Write-Out ""
  Write-Out ((T 'fixscript_written') -f $full, $count) Green
}

# =====================================================================
# メイン
# =====================================================================
if (-not (Test-Path $Path)) {
  Write-Host ((T 'err_path_notfound') -f $Path) -ForegroundColor Red
  exit 2
}

$files = @()
$item = Get-Item $Path
# jasna のフォルダ走査は拡張子でフィルタされるが単一ファイル指定は素通しになるため、
# どちらの経路かを Test-VideoFile から参照できるようにしておく
$script:IsFolderScan = $item.PSIsContainer
if ($item.PSIsContainer) {
  $files = Get-ChildItem -Path $Path -File -Recurse:$Recurse |
    Where-Object { $_.Extension.ToLower() -in $ScanExtensions } |
    Sort-Object FullName
  if (-not $files) {
    Write-Host ((T 'err_no_video') -f $Path) -ForegroundColor Red
    exit 2
  }
} else {
  $files = @($item)
}

# single モードのログは実行の先頭にヘッダを置く (auto モードはファイルごとに付ける)
if ($script:LogMode -eq "single") { Add-LogHeader $item.FullName }

Write-Out ((T 'scan_target') -f $files.Count, $Target, $Level) White
if ("jasna" -in $Targets) {
  Write-Out ((T 'scan_jasna_spec') -f $JasnaVersion, (Get-SegmentsNote)) White
}
if ("kukkiri" -in $Targets) {
  Write-Out ((T 'scan_kukkiri_spec') -f $KukkiriSpec.Version) White
}

$results = @()
foreach ($f in $files) {
  # auto モードは 1 ファイル 1 ログなので、検査ごとにバッファを作り直す
  # (ループ前のスキャン情報行は個々のログには要らないためここで捨てる)
  if ($script:LogMode -eq "auto") {
    $script:LogBuffer.Clear()
    $script:LogPending = ""
    Add-LogHeader $f.FullName
  }

  $results += Test-VideoFile $f
  Write-FileReport $results[-1]

  # ログはファイル単位で書き出す。長時間の走査を途中で閉じてもそこまでは残る
  if ($script:LogMode -eq "auto") {
    Save-LogBuffer (Join-Path $f.DirectoryName "$($f.Name).check.txt") -Overwrite
    if ($script:LogMode -eq "auto") { $script:LogCount++ }   # 書き出し失敗時は none に落ちる
  } elseif ($script:LogMode -eq "single") {
    Save-LogBuffer $script:LogPath
  }
}

# --- サマリ (複数ファイル時のみ) ---
if ($results.Count -gt 1) {
  Write-Out ""
  Write-Out (T 'summary_header') Cyan
  # Format-Table は使わない。長い日本語ファイル名がコンソール幅を使い切ると
  # AutoSize が判定列を黙って切り捨てるため。判定を先頭に置き 1 ファイル 1 行で出す
  # 判定ラベルの埋め幅は言語で変わる (英語の CAUTION 等は日本語より長い) ため、
  # 当該言語の最大ラベル長 +1 を列幅にして次の項目と密着しないようにする
  $padW = (@((T 'verdict_ok'), (T 'verdict_warn'), (T 'verdict_fail')) |
           Measure-Object -Property Length -Maximum).Maximum + 1
  foreach ($res in $results) {
    Write-Out "  " -NoNewline
    if ("lada" -in $Targets) {
      $v = Get-Verdict $res "lada"
      Write-Out "$(T 'label_lada'):" -NoNewline
      Write-Out (Get-VerdictLabel $v).PadRight($padW) (Get-VerdictColor $v) -NoNewline
    }
    if ("jasna" -in $Targets) {
      $v = Get-Verdict $res "jasna"
      Write-Out "$((T 'label_jasna') -f $JasnaVersion):" -NoNewline
      Write-Out (Get-VerdictLabel $v).PadRight($padW) (Get-VerdictColor $v) -NoNewline
    }
    if ("kukkiri" -in $Targets) {
      $v = Get-Verdict $res "kukkiri"
      Write-Out "$(T 'label_kukkiri'):" -NoNewline
      Write-Out (Get-VerdictLabel $v).PadRight($padW) (Get-VerdictColor $v) -NoNewline
    }
    Write-Out " $($res.File.Name)"
    # 判定列に出していないツールの finding を代表として出さないよう、対象ツールのものに絞る
    $shown = $res.Findings | Where-Object { $_.Scope -in (Get-RelevantScopes) }
    $first = $shown | Where-Object Severity -eq "FAIL" | Select-Object -First 1
    if (-not $first) { $first = $shown | Select-Object -First 1 }
    if ($first) { Write-Out "      $($first.Message)" DarkGray }
  }
}

# --- 修復スクリプトの書き出し ---
if ($FixScript) {
  Write-FixScriptFile $results $FixScript
}

# --- 終了コード: 対象ツールに関係する findings だけで決める ---
$relevantScopes = Get-RelevantScopes
$allRelevant = $results.Findings | Where-Object { $_.Scope -in $relevantScopes }

$exitCode = 0
if     ($allRelevant | Where-Object { $_.Severity -eq "FAIL" }) { $exitCode = 2 }
elseif ($allRelevant | Where-Object { $_.Severity -eq "WARN" }) { $exitCode = 1 }

# --- 検査結果ログの締め (サマリと終了コードを書き足して閉じる) ---
if ($script:LogMode -eq "single") {
  Add-LogLine ""
  Add-LogLine ((T 'log_exit') -f $exitCode)
  Save-LogBuffer $script:LogPath
  Write-Host ""
  Write-Host ((T 'log_written') -f $script:LogPath) -ForegroundColor Green
} elseif ($script:LogMode -eq "auto" -and $script:LogCount -gt 0) {
  Write-Host ""
  Write-Host ((T 'log_written_auto') -f $script:LogCount) -ForegroundColor Green
}

exit $exitCode
