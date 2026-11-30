// Tells the device that filed a report that its issue was closed, and whether it was done (closed as completed) or
// closed for another reason (not planned, a duplicate). Runs in the repository the reports go to (see README.md): the
// issue's hidden marker names the device, where to push and the words to show, and the push goes straight to Apple,
// so the app needn't be running. Node 20+, no dependencies.

import crypto from 'node:crypto'
import { readFile } from 'node:fs/promises'
import http2 from 'node:http2'
import { pathToFileURL } from 'node:url'

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i

/** The marker the app ends each issue with (`IssueFormat.marker`), named `name`, or null when there's none the
 * workflow can use: it needs the words, and a device to push to. Anyone who can edit the issue can edit the marker,
 * so everything that goes into the push's address is checked. */
export function fixMarker(body, name = 'bugfiler') {
  const escaped = name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
  const match = new RegExp(`<!-- ${escaped} (\\{.*?\\}) -->`, 's').exec(body ?? '')
  if (!match) return null
  let marker
  try {
    marker = JSON.parse(match[1])
  } catch {
    return null
  }
  if (typeof marker.title !== 'string' || typeof marker.body !== 'string') return null
  if (marker.phone !== undefined && !uuid.test(marker.phone)) return null
  return pushTarget(marker) || marker.phone ? marker : null
}

/** Where the marker says to push, or null: a hex device token, a bundle ID and APNs' environment. */
export function pushTarget(marker) {
  const { pushToken: token, pushTopic: topic, pushEnvironment: environment } = marker
  if (typeof token !== 'string' || !/^[0-9a-f]{16,200}$/i.test(token)) return null
  if (typeof topic !== 'string' || !/^[A-Za-z0-9.-]{1,155}$/.test(topic)) return null
  if (environment !== 'development' && environment !== 'production') return null
  return { token, topic, environment }
}

/** APNs' provider token: ES256, signed with the team's APNs key (a .p8). */
export function providerToken({ key, keyID, teamID, now = Date.now() }) {
  const encode = (object) => Buffer.from(JSON.stringify(object)).toString('base64url')
  const signed = `${encode({ alg: 'ES256', kid: keyID })}.${encode({ iss: teamID, iat: Math.floor(now / 1000) })}`
  const signature = crypto.sign('sha256', Buffer.from(signed), { key, dsaEncoding: 'ieee-p1363' })
  return `${signed}.${signature.toString('base64url')}`
}

/** `fixed`: closed as completed. Markers from before closings without a fix were told have only the fixed words. */
export function notification(marker, issueNumber, fixed) {
  const alert = fixed
    ? { title: marker.title, body: marker.body }
    : { title: marker.closedTitle ?? 'A problem you reported was closed', body: marker.closedBody ?? closedBody(marker.body) }
  alert.title = shorten(alert.title, 100)
  alert.body = shorten(alert.body, 300)
  return { aps: { alert, sound: 'default' }, report: marker.report, issue: issueNumber, fixed }
}

function closedBody(fixedBody) {
  const quote = /^You reported: “.*”/s.exec(fixedBody)
  return quote ? `${quote[0]}. It was closed without a fix.` : 'The problem you reported was closed without a fix.'
}

function shorten(text, length) {
  return text.length > length ? `${text.slice(0, length - 1)}…` : text
}

export function apnsHost(environment) {
  return environment === 'production' ? 'https://api.push.apple.com' : 'https://api.sandbox.push.apple.com'
}

/** Whether `topic` may be pushed to: any, unless the workflow lists the app's bundle IDs (`APNS_TOPICS`). */
export function allowedTopic(topic, topics) {
  const allowed = (topics ?? '').split(',').map((t) => t.trim()).filter(Boolean)
  return allowed.length === 0 || allowed.includes(topic)
}

/** Sends one push. Resolves to APNs' status and reason. */
export function push({ target, payload, token, id }) {
  return new Promise((resolve, reject) => {
    const client = http2.connect(apnsHost(target.environment))
    client.on('error', reject)
    const request = client.request({
      ':method': 'POST',
      ':path': `/3/device/${target.token}`,
      authorization: `bearer ${token}`,
      'apns-topic': target.topic,
      'apns-push-type': 'alert',
      'apns-priority': '10',
      'apns-collapse-id': id,
      'content-type': 'application/json',
    })
    let status = 0
    let body = ''
    request.on('response', (headers) => { status = headers[':status'] })
    request.setEncoding('utf8')
    request.on('data', (chunk) => { body += chunk })
    request.on('end', () => {
      client.close()
      resolve({ status, reason: body ? JSON.parse(body).reason : undefined })
    })
    request.on('error', (error) => { client.close(); reject(error) })
    request.end(JSON.stringify(payload))
  })
}

/** Issues filed before an app moved to BugFiler (screenthyme's) name only the phone: their builds kept each device's
 * token in `phones/<id>.json` in the repository instead. */
async function phoneFile(repository, phoneID, githubToken) {
  const response = await fetch(`https://api.github.com/repos/${repository}/contents/phones/${phoneID.toLowerCase()}.json`, {
    headers: {
      authorization: `Bearer ${githubToken}`,
      accept: 'application/vnd.github.raw+json',
      'x-github-api-version': '2022-11-28',
    },
  })
  if (response.status === 404) return null
  if (!response.ok) throw new Error(`GitHub ${response.status} for phones/${phoneID}.json`)
  const phone = await response.json()
  return pushTarget({ pushToken: phone.token, pushTopic: phone.topic, pushEnvironment: phone.environment })
}

async function main() {
  const env = process.env
  const event = JSON.parse(await readFile(env.GITHUB_EVENT_PATH, 'utf8'))
  const issue = event.issue
  if (issue?.state !== 'closed') return console.log('Not closed: nothing to send.')
  const fixed = issue.state_reason === 'completed'
  const marker = fixMarker(issue.body, env.BUGFILER_MARKER || 'bugfiler')
  if (!marker) return console.log(`Issue #${issue.number} wasn't filed by a device that can be told.`)
  const target = pushTarget(marker) ?? (marker.phone && await phoneFile(env.GITHUB_REPOSITORY, marker.phone, env.GITHUB_TOKEN))
  if (!target) return console.log(`No push token for issue #${issue.number}'s device yet.`)
  if (!allowedTopic(target.topic, env.APNS_TOPICS)) {
    throw new Error(`Issue #${issue.number}'s marker names ${target.topic}, which APNS_TOPICS doesn't list.`)
  }
  for (const name of ['APNS_KEY', 'APNS_KEY_ID', 'APNS_TEAM_ID']) {
    if (!env[name]) throw new Error(`The ${name} secret isn't set.`)
  }
  const token = providerToken({ key: env.APNS_KEY, keyID: env.APNS_KEY_ID, teamID: env.APNS_TEAM_ID })
  // One notification per issue: a later closing replaces the earlier one's.
  const payload = notification(marker, issue.number, fixed)
  const result = await push({ target, payload, token, id: `issue-${issue.number}` })
  if (result.status === 200) {
    return console.log(`Told the device that issue #${issue.number} was closed`
      + (fixed ? ' as done.' : ` without being done (${issue.state_reason ?? 'no reason'}).`))
  }
  // 410: the app was deleted, or the token is stale.
  const message = `APNs ${result.status}: ${result.reason ?? 'no reason given'}`
  if (result.status === 410) return console.log(message)
  throw new Error(message)
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    console.error(error.message)
    process.exit(1)
  })
}
