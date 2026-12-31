// Activity notifications are independent of the notch and its live-call state.
function activityNotification(event) {
  if (event.systemNotification === false || !event.title) return null;
  return { title: String(event.title).slice(0, 200), body: String(event.subtitle || '').slice(0, 600) };
}
module.exports = { activityNotification };
