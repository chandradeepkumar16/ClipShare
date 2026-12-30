// Preserve the notification's title and body all the way to the native notch.
// Content has already been filtered by the Android user's privacy preference.
function notificationPresentation(item) {
  const text = (value, limit) => String(value || '').slice(0, limit);
  const notification = {
    key: text(item.key, 240), appName: text(item.appName || 'Phone', 120),
    sourceName: text(item.sourceName, 100),
    title: text(item.title || 'New notification', 300), message: text(item.message, 4000),
    contentVisibility: text(item.contentVisibility || 'source-provided', 40)
  };
  return { title: notification.appName, subtitle: notification.title,
    kind: 'notification', notification };
}
module.exports = { notificationPresentation };
