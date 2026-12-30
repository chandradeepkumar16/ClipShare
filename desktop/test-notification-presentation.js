const { test } = require('node:test');
const assert = require('node:assert/strict');
const { notificationPresentation } = require('./notification-presentation');

test('notch receives full multiline notification content, including Unicode', () => {
  const body = 'Draft ready — café\nSecond message from the conversation';
  const activity = notificationPresentation({ key: 'phone:item', appName: 'Messages',
    sourceName: 'My phone', title: 'Project chat', message: body });
  assert.equal(activity.notification.title, 'Project chat');
  assert.equal(activity.notification.message, body);
  assert.equal(activity.notification.sourceName, 'My phone');
  assert.equal(activity.kind, 'notification');
});

test('notch keeps privacy-filtered and Android-redacted content as received', () => {
  for (const message of ['Content hidden by your NearBind privacy setting', 'Sensitive notification content hidden']) {
    const activity = notificationPresentation({ title: 'New notification', message,
      contentVisibility: 'user-hidden' });
    assert.equal(activity.notification.message, message);
    assert.equal(activity.notification.contentVisibility, 'user-hidden');
  }
});

test('long content remains bounded and missing fields have readable defaults', () => {
  assert.equal(notificationPresentation({ message: 'x'.repeat(5000) }).notification.message.length, 4000);
  assert.equal(notificationPresentation({}).notification.title, 'New notification');
});
