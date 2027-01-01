// Keeps one comment on a pull request with where its preview is and how to install it.
// website.yml runs `node scripts/pr-comment.mjs`. Every run looks at what is really published and
// deployed, so the order that runs happen in doesn't matter.
import { readFileSync } from "node:fs"
import { setTimeout as sleep } from "node:timers/promises"
import { pathToFileURL } from "node:url"
import { channelOf, HOST, hostOf } from "./branch.mjs"

export const MARKER = "<!-- patch-preview-comment -->"
const AUTHOR = "github-actions[bot]"
const DAY = 24 * 60 * 60 * 1000
const EXPIRES_AFTER = 30 * DAY

/** The Apps run that built a preview version. Nothing for `stable` versions. */
export function runOf(version) {
  const match = /^\d+\.\d+\.\d+-preview\.(\d+)$/.exec(version ?? "")
  return match ? Number(match[1]) : undefined
}

/**
 * Which state a pull request's preview is in. Nothing if its comment should stay as it is.
 *
 * - `removal` is why the branch's website is gone: `merged` (any pull request of it), `deleted` or `manual`.
 * - `manifest` is what is on the branch's channel.
 * - `builds` are the runs of Apps for the head commit.
 * - `live` is the commit and the channel of the website that is up.
 */
export function stateOf({ pr, removal, manifest, builds = [], live }) {
  const { ref: branch, sha } = pr.head
  // website.yml keeps the site of `preview` when it is merged.
  if (pr.merged_at && branch !== "preview") return { kind: "removed", why: "merged" }
  if (removal) return { kind: "removed", why: removal === "merged" ? "shared" : removal }
  if (pr.merged_at) return { kind: "kept" }
  if (pr.state !== "open") return undefined
  const ours = live?.channel === channelOf(branch)
  const run = runOf(manifest?.version)
  const built = run !== undefined && builds.some((it) => it.run_number === run)
  if (built && ours && live.commit === sha) {
    return { kind: "ready", sha, version: manifest.version, published: manifest.published_at }
  }
  // Apps only succeeds once it has published. Running it again makes it unfinished, and so "building".
  if (!manifest && builds.some((it) => it.conclusion === "success")) return { kind: "expired", sha }
  // An earlier commit's build can be there to install while this one's is made.
  return { kind: "building", sha, built, installs: ours && manifest ? manifest.version : "stable" }
}

const fence = (language, command) => `\`\`\`${language}\n${command}\n\`\`\``

const place = (host) =>
  [
    `**Website:** https://${host}`,
    "**macOS and Linux**",
    fence("sh", `curl -fsSL https://${host}/install.sh | sh`),
    "**Windows**",
    fence("powershell", `irm https://${host}/install.ps1 | iex`),
  ].join("\n\n")

function expiry(published) {
  const time = Date.parse(published ?? "")
  const date = Number.isNaN(time) ? "" : ` (on ${new Date(time + EXPIRES_AFTER).toISOString().slice(0, 10)})`
  return `This build expires 30 days after it was published${date}. The commands then fail, or install \`stable\` if the website was deployed again since.`
}

export function format({ branch, repo, state }) {
  const host = hostOf(branch)
  const commit = state.sha && `[\`${state.sha.slice(0, 7)}\`](https://github.com/${repo}/commit/${state.sha})`
  const parts = [MARKER]
  switch (state.kind) {
    case "building":
      parts.push(
        "### Preview: building",
        state.built
          ? `The build of ${commit} is published, but the website doesn't have it yet. Until then, the commands below install \`${state.installs}\`.`
          : `${commit} is building. Until its build is published, the commands below install ${
              state.installs === "stable" ? "`stable`, not this branch" : `\`${state.installs}\`, from an earlier commit`
            }.`,
        place(host),
      )
      break
    case "expired":
      parts.push(
        "### Preview: expired",
        `The build of ${commit} expired, so there is nothing to install. Push a commit or run Apps again for a new one.`,
        `**Website:** https://${host}`,
      )
      break
    case "ready":
      parts.push("### Preview: ready", `Version \`${state.version}\`, from ${commit}.`, place(host))
      // Only `preview-<slug>` channels expire.
      if (branch !== "preview") parts.push(expiry(state.published))
      break
    case "kept":
      parts.push(
        "### Preview: merged",
        "This pull request is merged. The website of `preview` stays up, and installs the latest `beta` build.",
        place(host),
      )
      break
    case "removed":
      parts.push(
        "### Preview: removed",
        state.why === "deleted" && branch === "preview"
          ? `The branch was deleted, so ${host} gets no more builds.` // website.yml leaves this site up.
          : `${
              {
                merged: "This pull request was merged",
                shared: "Another pull request of this branch was merged",
                deleted: "The branch was deleted",
                manual: "It was taken down by hand",
              }[state.why]
            }, so ${host} and its installers are gone.`,
      )
      break
  }
  return `${parts.join("\n\n")}\n`
}

/** What a run of website.yml is about. Nothing if it has no pull request to comment on. */
export function targetOf({ name, event, ref, repo }) {
  if (name === "pull_request") {
    const { number, head, merged } = event.pull_request
    if (head.repo?.full_name !== repo || head.ref === "main") return undefined
    // That took the website away from every pull request of the branch. The one of `preview` stays.
    if (event.action === "closed" && merged && head.ref !== "preview") return { branch: head.ref, removal: "merged" }
    return { branch: head.ref, number }
  }
  let target
  if (name === "delete") target = event.ref_type === "branch" && { branch: event.ref, removal: "deleted" }
  else if (name === "workflow_dispatch" && event.inputs?.remove) target = { branch: event.inputs.remove, removal: "manual" }
  else if (name === "push" || name === "workflow_dispatch") {
    target = ref.startsWith("refs/heads/") && { branch: ref.slice("refs/heads/".length), deployed: true }
  }
  return target && target.branch !== "main" ? target : undefined
}

export function github({ repo, token, api = "https://api.github.com", fetch = globalThis.fetch }) {
  async function call(method, path, body) {
    const response = await fetch(`${api}/repos/${repo}${path}`, {
      method,
      headers: {
        accept: "application/vnd.github+json",
        authorization: `Bearer ${token}`,
        "x-github-api-version": "2022-11-28",
      },
      body: body && JSON.stringify(body),
      signal: AbortSignal.timeout(20_000),
    })
    if (!response.ok) throw new Error(`${method} ${path}: ${response.status} ${await response.text()}`)
    return response.json()
  }
  async function all(path) {
    const found = []
    for (let page = 1; ; page++) {
      const items = await call("GET", `${path}${path.includes("?") ? "&" : "?"}per_page=100&page=${page}`)
      found.push(...items)
      if (items.length < 100) return found
    }
  }
  return {
    pull: (number) => call("GET", `/pulls/${number}`),
    pulls: (branch, state) =>
      all(`/pulls?state=${state}&head=${encodeURIComponent(`${repo.split("/")[0]}:${branch}`)}`),
    /** The runs of Apps that publish a build of this commit of this branch. Those of pull requests don't. */
    async builds({ ref, sha }) {
      const { workflow_runs } = await call("GET", `/actions/workflows/apps.yml/runs?head_sha=${sha}&per_page=100`)
      return workflow_runs.filter((it) => it.head_sha === sha && it.head_branch === ref && it.event !== "pull_request")
    },
    comments: (number) => all(`/issues/${number}/comments`),
    create: (number, body) => call("POST", `/issues/${number}/comments`, { body }),
    edit: (id, body) => call("PATCH", `/issues/comments/${id}`, { body }),
  }
}

export function web({ fetch = globalThis.fetch, wait = () => sleep(2000) } = {}) {
  const get = (url) => fetch(url, { headers: { "cache-control": "no-cache" }, signal: AbortSignal.timeout(10_000) })
  return {
    /** What is on a channel. Nothing if it has no build, or had one that expired. */
    async manifest(channel) {
      const url = `https://${HOST}/release/desktop/${channel}.json`
      const response = await get(url)
      if (response.status === 404) return undefined
      if (!response.ok) throw new Error(`${url}: ${response.status}`)
      return response.json()
    },
    /** The website that is up. Nothing if there is none: a new host has no address yet. */
    async live(host, attempts = 3) {
      for (let attempt = 1; attempt <= attempts; attempt++) {
        if (attempt > 1) await wait()
        try {
          const [page, script] = await Promise.all(
            ["", "install.sh"].map(async (path) => {
              const response = await get(`https://${host}/${path}`)
              if (response.status === 429 || response.status >= 500) throw new Error(`${response.status}`)
              return response.ok ? response.text() : ""
            }),
          )
          return {
            commit: /data-commit="([0-9a-f]+)"/.exec(page)?.[1],
            channel: /^channel="([a-z0-9-]+)"$/m.exec(script)?.[1],
          }
        } catch {
          // It can't be reached right now, or at all.
        }
      }
      return undefined
    },
  }
}

async function look({ pr, removal, gh, site, attempts }) {
  if (pr.state !== "open" || removal) return stateOf({ pr, removal })
  const branch = pr.head.ref
  const [manifest, builds, live] = await Promise.all([
    site.manifest(channelOf(branch)),
    gh.builds(pr.head),
    site.live(hostOf(branch), attempts),
  ])
  return stateOf({ pr, manifest, builds, live })
}

/** Brings the comments of a target up to date. Gives back what it did, for the log. */
export async function update({ target, repo, gh, site, tries = 15, wait = () => sleep(6000) }) {
  const { branch, number, removal, deployed } = target
  const found = number ? [await gh.pull(number)] : await gh.pulls(branch, removal ? "all" : "open")
  const done = []
  for (const pr of found) {
    // Forks can have a branch of the same name.
    if (pr.head.repo?.full_name !== repo || pr.head.ref !== branch || branch === "main") continue
    let state = await look({ pr, removal, gh, site })
    // A deployment takes a moment to be everywhere, and nothing runs this again after it.
    for (let left = tries; deployed && state.kind === "building" && state.built && left > 0; left--) {
      await wait()
      state = await look({ pr, removal, gh, site, attempts: 1 })
    }
    if (!state) continue
    const body = format({ branch, repo, state })
    const old = (await gh.comments(pr.number)).find((it) => it.user?.login === AUTHOR && it.body?.startsWith(MARKER))
    let did = "unchanged"
    if (old && old.body.trim() !== body.trim()) {
      await gh.edit(old.id, body)
      did = "edited"
    } else if (!old && pr.state === "open" && !removal) {
      await gh.create(pr.number, body)
      did = "created"
    } else if (!old) did = "no comment"
    done.push({ number: pr.number, state: state.kind, did })
  }
  return done
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const { GITHUB_EVENT_NAME: name, GITHUB_EVENT_PATH, GITHUB_REF: ref, GITHUB_REPOSITORY: repo, GITHUB_API_URL: api, GH_TOKEN: token } = process.env
  const target = targetOf({ name, event: JSON.parse(readFileSync(GITHUB_EVENT_PATH, "utf8")), ref, repo })
  let done = []
  for (let left = 2; target; left--) {
    try {
      done = await update({ target, repo, gh: github({ repo, token, api }), site: web() })
      break
    } catch (error) {
      // It looks for the comment anew, so trying again can't make a second one.
      if (left === 0) throw error
      console.log(`Trying again: ${error.message}`)
      await sleep(5000)
    }
  }
  for (const { number, state, did } of done) console.log(`#${number}: ${state}, ${did}`)
  if (done.length === 0) console.log("Nothing to comment on.")
}
