/// `Stream.whereType<T>()`, which dart:async does not provide.
///
/// Used where a stream carrying a sealed union is handed to a consumer that
/// only knows one arm of it - narrowing at the edge rather than making every
/// screen switch on a kind it has no use for.
extension WhereType<T> on Stream<T> {
  Stream<R> whereType<R extends T>() => where((event) => event is R).cast<R>();
}
