/// Values a page does not have to wait for.
library;

/// A value a page may start without.
///
/// A Future handed to a page is awaited before the page is rendered. One
/// wrapped in this class is only awaited where the page shows it, so a server
/// can send everything above that place first:
///
/// ```dart
/// data: (page, params, query) => {
///   'post': posts.find(params['slug']!),            // needed at once
///   'comments': Deferred(comments.of(params['slug']!)), // may follow
/// }
/// ```
/// ```jsx
/// <Await value={comments} error={<p>Comments are not available.</p>}>
///   {(list) => <ul>{list.map((c) => <li>{c.text}</li>)}</ul>}
/// </Await>
/// ```
class Deferred<T> {
  Deferred(this.future) {
    // Reported where the value is shown, which may be later than it fails.
    future.ignore();
  }

  final Future<T> future;
}
