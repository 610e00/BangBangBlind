/// 對應 CODING_RULES.md 的統一回傳結構
/// {
///   "status": "success" | "error",
///   "message": "說明",
///   "data": {} | null
/// }
class ApiResponse<T> {
  final String status;
  final String message;
  final T? data;

  const ApiResponse({
    required this.status,
    required this.message,
    required this.data,
  });

  bool get isSuccess => status == 'success';

  factory ApiResponse.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic> json) fromJsonData,
  ) {
    final rawData = json['data'];
    return ApiResponse<T>(
      status: json['status'] as String,
      message: json['message'] as String,
      data: rawData == null
          ? null
          : fromJsonData(rawData as Map<String, dynamic>),
    );
  }
}
