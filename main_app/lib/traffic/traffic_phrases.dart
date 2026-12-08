/// 行人號誌所有播報用詞,全部集中在這個檔案。要改說法只改這裡。
/// 標「(使用者提供)」的是你 11/4 給的用詞;標「(新增)」的是我補的,不滿意請直接改字。
class TrafficPhrases {
  TrafficPhrases._();

  /// 快到路口(階段 3 GPS 觸發用) (使用者提供)
  static const String nearCrossing = '前有路口';

  /// 開始確認號誌 (新增)
  static const String checking = '正在確認號誌';

  /// 綠燈且讀到穩定秒數(連續兩次讀數一致) (使用者提供:綠燈剩XX秒)
  static String greenWithSeconds(int s) => '綠燈剩$s秒';

  /// 綠燈但只讀到一次秒數 (使用者提供)
  static String greenApprox(int s) => '綠燈,約剩$s秒';

  /// 綠燈但沒有秒數或讀不到秒數 (使用者提供)
  static const String greenNoSeconds = '綠燈 無秒數';

  /// 看到多個號誌(紅綠同時出現) (使用者提供)
  static const String multiple = '看到多個號誌,請面向要穿越的方向';

  /// 完全沒看到號誌 (使用者提供)
  static const String none = '沒有確認到號誌';

  /// 紅燈,以及綠燈轉紅燈 (使用者提供)
  static const String red = '紅燈';

  /// 辨識功能暫時不能用(模型載入失敗、鏡頭持續拍不到) (使用者提供)
  static const String unavailable = '號誌辨識暫時無法使用';
}
