// node --test Workflow/*.test.mjs
import assert from 'node:assert/strict'
import crypto from 'node:crypto'
import test from 'node:test'
import { allowedTopic, apnsHost, fixMarker, notification, providerToken, pushTarget } from './notify-closed.mjs'

// As `IssueFormat.marker(of:)` ends an issue for a report with a push target (IssueFormatTests).
const body = 'It says --> nothing\n\n<sub>Filed by TestApp · report 12345678-0000-0000-0000-000000000000</sub>\n\n'
  + '<!-- bugfiler {"body":"You reported: “It says --\\u003e nothing” Thanks for telling us!",'
  + '"closedBody":"You reported: “It says --\\u003e nothing”. It was closed without a fix.",'
  + '"closedTitle":"A problem you reported was closed","phone":"abcdef00-0000-0000-0000-000000000000",'
  + '"pushEnvironment":"development","pushToken":"beef0123beef0123beef","pushTopic":"com.example.app",'
  + '"report":"12345678-0000-0000-0000-000000000000","title":"A problem you reported is fixed"} -->'

test('reads the marker and where to push', () => {
  const marker = fixMarker(body)
  assert.equal(marker.body, 'You reported: “It says --> nothing” Thanks for telling us!')
  assert.deepEqual(pushTarget(marker), { token: 'beef0123beef0123beef', topic: 'com.example.app', environment: 'development' })
  assert.deepEqual(notification(marker, 7, true), {
    aps: { alert: { title: 'A problem you reported is fixed', body: marker.body }, sound: 'default' },
    report: '12345678-0000-0000-0000-000000000000',
    issue: 7,
    fixed: true,
  })
  assert.deepEqual(notification(marker, 7, false).aps.alert, {
    title: 'A problem you reported was closed',
    body: 'You reported: “It says --> nothing”. It was closed without a fix.',
  })
})

test("the marker name is the app's", () => {
  const screenthyme = body.replace('<!-- bugfiler ', '<!-- screenthyme-fixed ')
  assert.equal(fixMarker(screenthyme), null)
  assert.equal(fixMarker(screenthyme, 'screenthyme-fixed').phone, 'abcdef00-0000-0000-0000-000000000000')
  assert.equal(fixMarker(body.replace('<!-- bugfiler ', '<!-- bugfilerX ')), null)
})

test('a marker with only a phone still counts: its token is in phones/<id>.json', () => {
  const old = '<!-- screenthyme-fixed {"phone":"abcdef00-0000-0000-0000-000000000000","title":"t","body":"b"} -->'
  const marker = fixMarker(old, 'screenthyme-fixed')
  assert.equal(pushTarget(marker), null)
  assert.equal(marker.phone, 'abcdef00-0000-0000-0000-000000000000')
})

test('closed without a fix, from a marker that has only the fixed words', () => {
  const old = { phone: 'abcdef00-0000-0000-0000-000000000000', title: 'A problem you reported is fixed',
    body: 'You reported: “The timer says zero” Thanks for telling us!' }
  assert.deepEqual(notification(old, 7, false).aps.alert, {
    title: 'A problem you reported was closed',
    body: 'You reported: “The timer says zero”. It was closed without a fix.',
  })
  const pictures = { ...old, body: 'The problem you reported on Nov 18 is fixed. Thanks for telling us!' }
  assert.equal(notification(pictures, 7, false).aps.alert.body, 'The problem you reported was closed without a fix.')
})

test('long words are shortened to fit a notification', () => {
  const alert = notification({ title: 't'.repeat(150), body: 'b'.repeat(500) }, 1, true).aps.alert
  assert.equal(alert.title.length, 100)
  assert.equal(alert.body.length, 300)
  assert.ok(alert.body.endsWith('…'))
})

test('ignores issues without a usable marker', () => {
  assert.equal(fixMarker('Filed by hand'), null)
  assert.equal(fixMarker(null), null)
  assert.equal(fixMarker('<!-- bugfiler {not json} -->'), null)
  assert.equal(fixMarker('<!-- bugfiler {"report":"12345678-0000-0000-0000-000000000000"} -->'), null)
  assert.equal(fixMarker('<!-- bugfiler {"phone":"../../etc","title":"a","body":"b"} -->'), null)
  assert.equal(fixMarker('<!-- bugfiler {"title":"a","body":"b","pushToken":"beef0123beef0123"} -->'), null)
})

test("an edited marker can't aim the push anywhere else", () => {
  const good = { pushToken: 'beef0123beef0123', pushTopic: 'com.example.app', pushEnvironment: 'production' }
  assert.ok(pushTarget(good))
  assert.equal(pushTarget({ ...good, pushToken: 'beef/../../3/device/x' }), null)
  assert.equal(pushTarget({ ...good, pushTopic: 'com.example.app\r\nx-evil: 1' }), null)
  assert.equal(pushTarget({ ...good, pushEnvironment: 'staging' }), null)
  assert.ok(allowedTopic('com.example.app', undefined))
  assert.ok(allowedTopic('com.example.app', ' com.example.app , com.example.other'))
  assert.ok(!allowedTopic('com.someone.else', 'com.example.app'))
})

test('signs a provider token APNs can check', () => {
  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'P-256' })
  const key = privateKey.export({ type: 'pkcs8', format: 'pem' })
  const token = providerToken({ key, keyID: 'KEY123', teamID: 'TEAM456', now: 1_700_000_000_500 })
  const [head, claims, signature] = token.split('.')
  assert.deepEqual(JSON.parse(Buffer.from(head, 'base64url')), { alg: 'ES256', kid: 'KEY123' })
  assert.deepEqual(JSON.parse(Buffer.from(claims, 'base64url')), { iss: 'TEAM456', iat: 1_700_000_000 })
  assert.equal(Buffer.from(signature, 'base64url').length, 64)
  assert.ok(crypto.verify('sha256', Buffer.from(`${head}.${claims}`),
    { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(signature, 'base64url')))
})

test('development builds go to the sandbox', () => {
  assert.equal(apnsHost('development'), 'https://api.sandbox.push.apple.com')
  assert.equal(apnsHost('production'), 'https://api.push.apple.com')
})
