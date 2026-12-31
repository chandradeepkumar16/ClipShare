const { sanitizePhoneNumber } = require('./call-history-store');

function callbackPayload(body = {}, record) {
  const sourceId = String(body.sourceId || record?.sourceId || '');
  const displayName = String(body.displayName || record?.displayName || '').slice(0, 80);
  const rawNumber = String(body.phoneNumber || record?.phoneNumber || '').trim();
  const callKind = String(body.callKind || record?.callKind || 'phone').toLowerCase();
  if (!sourceId || sourceId.length > 128) throw new Error('Missing phone sourceId');
  if (!['phone', 'whatsapp'].includes(callKind)) throw new Error('Unsupported callback type');
  if (rawNumber && (!/^\+?[0-9 ().-]+$/.test(rawNumber) || !/^\+?[0-9]{3,15}$/.test(sanitizePhoneNumber(rawNumber))))
    throw new Error('Invalid callback number');
  const phoneNumber = sanitizePhoneNumber(rawNumber);
  if (!phoneNumber && !displayName) throw new Error('Choose a caller before requesting a callback');
  return { sourceId, displayName, phoneNumber, callKind, preview: body.preview === true };
}
module.exports = { callbackPayload };
