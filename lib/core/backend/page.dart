/// A cursor-paginated list response: `{"data": [...], "next_cursor": "..."}`.
///
/// `next_cursor` is an opaque base64 token — pass it back verbatim as
/// `?cursor=`. **Never construct or modify one.** Paging by offset over the
/// order feed silently skips and repeats rows, which on a feed where orders are
/// arriving while you scroll is exactly the failure you would not notice.
class Page<T> {
  const Page(this.data, this.nextCursor);

  final List<T> data;
  final String? nextCursor; // null = last page

  bool get hasMore => nextCursor != null;

  factory Page.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) item,
  ) => Page(
    (json['data'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(item)
        .toList(),
    json['next_cursor'] as String?,
  );

  /// For the endpoints that return `{"data": []}` with no cursor at all.
  static List<T> listFromJson<T>(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) item,
  ) => (json['data'] as List? ?? const [])
      .cast<Map<String, dynamic>>()
      .map(item)
      .toList();
}
