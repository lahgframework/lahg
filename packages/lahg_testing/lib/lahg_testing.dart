/// Helpers for tests of LAHG applications, components and plugins, run by
/// `dart test` like any others.
///
/// * [renderComponent] renders a component as the server does, and
///   [Rendered] finds things in the result: by label, by role, by selector.
/// * [isAccessible] fails for fields without a label, buttons without a name
///   and other things that shut people out.
/// * [serveFiles] and [startServer] run an application for one test;
///   [TestClient] talks to it like a browser, cookies and CSRF included.
/// * [Browser] is a real, headless Chrome: for events, focus and hydration.
/// * [startPlugins] and [checkPluginLifecycle] are for plugins.
///
/// Everything started by them ends with the test. Add this package to
/// `dev_dependencies`: it is not made for running applications.
library;

export 'src/accessibility.dart';
export 'src/browser.dart';
export 'src/component.dart';
export 'src/fixtures.dart';
export 'src/plugins.dart';
export 'src/server.dart';
