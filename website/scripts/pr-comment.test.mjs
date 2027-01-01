import assert from "node:assert/strict"
import { test } from "node:test"
import { channelOf, hostOf } from "./branch.mjs"
import { format, github, MARKER, runOf, stateOf, targetOf, update, web } from "./pr-comment.mjs"

const repo = "smrdotgg/patch"
const branch = "t3/New_Thing"
const host = "t3-new-thing-patch.smr.gg"
const channel = "preview-t3-new-thing"
const one = "1".repeat(40)
const two = "2".repeat(40)
const bot = { login: "github-actions[bot]" }

const pull = (more = {}, head = {}) => ({
  number: 7,
  state: "open",
  merged_at: null,
  ...more,
  head: { ref: branch, sha: one, repo: { full_name: repo }, ...head },
})
const build = (run, prefix = "0.0.0") => ({
  version: `${prefix}-preview.${run}`,
  published_at: "2027-01-01T10:57:58.220Z",
})

/** GitHub and the web as they would be. `runs` is the commit that each finished run of Apps built. */
function world({ prs = [pull()], comments = [], manifests = {}, runs = {}, sites = {} } = {}) {
  const it = { prs, comments, manifests, runs, sites, calls: [] }
  it.gh = {
    pull: async (number) => it.prs.find((pr) => pr.number === number),
    pulls: async (name, state) => it.prs.filter((pr) => pr.head.ref === name && (state === "all" || pr.state === state)),
    builds: async ({ sha }) =>
      Object.keys(it.runs)
        .filter((run) => it.runs[run] === sha)
        .map((run) => ({ run_number: Number(run), conclusion: "success" })),
    comments: async (number) => it.comments.filter((comment) => comment.number === number),
    create: async (number, body) => {
      it.calls.push("create")
      it.comments.push({ id: it.comments.length + 1, number, user: bot, body })
    },
    edit: async (id, body) => {
      it.calls.push("edit")
      it.comments.find((comment) => comment.id === id).body = body
    },
  }
  it.site = { manifest: async (name) => it.manifests[name], live: async (name) => it.sites[name] }
  it.update = (target, more) => update({ target, repo, gh: it.gh, site: it.site, wait: async () => {}, ...more })
  return it
}
const opened = { branch, number: 7 }
const deployed = { branch, deployed: true }

const commands = (body) => [...body.matchAll(/^```(\w+)\n([^`]*)\n```$/gm)].map(([, language, text]) => [language, text])
const both = (at) => [
  ["sh", `curl -fsSL https://${at}/install.sh | sh`],
  ["powershell", `irm https://${at}/install.ps1 | iex`],
]

test("the run of a version", () => {
  assert.equal(runOf("0.0.0-preview.167"), 167)
  assert.equal(runOf("0.1.0-preview.167"), 167)
  for (const version of ["0.1.167", "0.0.0-preview.167`x", "", undefined]) assert.equal(runOf(version), undefined)
})

test("the host and channel are branch.mjs's", () => {
  assert.equal(hostOf(branch), host)
  assert.equal(channelOf(branch), channel)
})

test("from opened to merged, in one comment", async () => {
  const it = world()
  await it.update(opened)
  let [{ body }] = it.comments
  assert.ok(body.startsWith(MARKER))
  assert.match(body, /Preview: building/)
  assert.match(body, /\[`1111111`\]\(https:\/\/github.com\/smrdotgg\/patch\/commit\/1{40}\)/)
  assert.match(body, /install `stable`, not this branch/)
  assert.match(body, new RegExp(`https://${host}$`, "m"))
  assert.deepEqual(commands(body), both(host))

  // The first deployment is before there is a build.
  it.sites[host] = { commit: one, channel: "stable" }
  assert.deepEqual(await it.update(deployed), [{ number: 7, state: "building", did: "unchanged" }])

  it.manifests[channel] = build(161)
  it.runs[161] = one
  it.sites[host] = { commit: one, channel }
  await it.update(deployed)
  body = it.comments[0].body
  assert.match(body, /Preview: ready/)
  assert.match(body, /Version `0\.0\.0-preview\.161`, from \[`1111111`\]/)
  assert.match(body, /expires 30 days after it was published \(on 2027-01-31\)/)
  assert.deepEqual(commands(body), both(host))

  // The second push: the website is there first, with the first build still on the channel.
  it.prs = [pull({}, { sha: two })]
  await it.update(opened)
  body = it.comments[0].body
  assert.match(body, /Preview: building/)
  assert.match(body, /\[`2222222`\].* is building/)
  assert.match(body, /install `0\.0\.0-preview\.161`, from an earlier commit/)
  it.sites[host] = { commit: two, channel }
  await it.update(deployed)
  assert.equal(it.comments[0].body, body)

  it.manifests[channel] = build(168)
  it.runs[168] = two
  await it.update(deployed)
  assert.match(it.comments[0].body, /Version `0\.0\.0-preview\.168`, from \[`2222222`\]/)

  it.prs = [pull({ state: "closed", merged_at: "2027-01-02T00:00:00Z" }, { sha: two })]
  await it.update(opened)
  body = it.comments[0].body
  assert.match(body, /Preview: removed/)
  assert.match(body, /was merged/)
  assert.deepEqual(commands(body), [])

  // The branch is deleted later, which changes nothing.
  assert.deepEqual(await it.update({ branch, removal: "deleted" }), [{ number: 7, state: "removed", did: "unchanged" }])
  assert.equal(it.comments.length, 1)
  assert.deepEqual(it.calls, ["create", "edit", "edit", "edit", "edit"])
})

test("opened when the branch is already built and deployed", async () => {
  const it = world({ manifests: { [channel]: build(161) }, runs: { 161: one }, sites: { [host]: { commit: one, channel } } })
  assert.deepEqual(await it.update(opened), [{ number: 7, state: "ready", did: "created" }])
})

test("ready needs the build, the channel and the commit", () => {
  const all = { pr: pull(), manifest: build(1), builds: [{ run_number: 1 }], live: { commit: one, channel } }
  assert.equal(stateOf(all).kind, "ready")
  const lacking = { builds: [{ run_number: 2 }], live: undefined }
  for (const [key, value] of Object.entries(lacking)) assert.equal(stateOf({ ...all, [key]: value }).kind, "building")
  assert.equal(stateOf({ ...all, live: { commit: one, channel: "stable" } }).installs, "stable")
  assert.equal(stateOf({ ...all, live: { commit: two, channel } }).installs, "0.0.0-preview.1")
  assert.match(format({ branch, repo, state: stateOf({ ...all, live: undefined }) }), /is published, but the website/)
})

test("waits for a deployment to be everywhere, and not without one", async () => {
  const old = { commit: one, channel: "stable" }
  const it = world({ manifests: { [channel]: build(1) }, runs: { 1: one }, sites: { [host]: old } })
  let waits = 0
  const wait = async () => {
    if (++waits === 3) it.sites[host] = { commit: one, channel }
  }
  assert.equal((await it.update(opened, { wait }))[0].state, "building")
  assert.equal(waits, 0)
  assert.equal((await it.update(deployed, { wait }))[0].state, "ready")
  assert.equal(waits, 3)
  it.sites[host] = old
  assert.equal((await it.update(deployed, { tries: 2 }))[0].state, "building")
})

test("an expired build is not one that is being made", async () => {
  // Also when the website was deployed again since, which puts it on `stable`.
  for (const on of [channel, "stable"]) {
    const it = world({ runs: { 161: one }, sites: { [host]: { commit: one, channel: on } } })
    for (const target of [opened, deployed]) assert.equal((await it.update(target))[0].state, "expired")
    assert.match(it.comments[0].body, /Preview: expired/)
    assert.deepEqual(commands(it.comments[0].body), [])
    it.prs = [pull({}, { sha: two })]
    assert.equal((await it.update(opened))[0].state, "building")
  }
  // Nor is one that failed, or that is made again.
  for (const conclusion of ["failure", "cancelled", null]) {
    const state = stateOf({ pr: pull(), builds: [{ run_number: 161, conclusion }], live: { commit: one, channel: "stable" } })
    assert.equal(state.kind, "building")
  }
})

test("a merge takes the preview of every pull request of the branch", async () => {
  const other = pull({ number: 8 })
  const it = world({
    prs: [pull(), other, pull({ number: 9 })],
    manifests: { [channel]: build(161) },
    runs: { 161: one },
    sites: { [host]: { commit: one, channel } },
  })
  await it.update(opened)
  await it.update({ branch, number: 8 })
  const merged = pull({ state: "closed", merged_at: "2027-01-02T00:00:00Z", merged: true })
  it.prs[0] = merged
  it.sites = {}
  const target = targetOf({ name: "pull_request", event: { action: "closed", pull_request: merged }, repo })
  assert.deepEqual(await it.update(target), [
    { number: 7, state: "removed", did: "edited" },
    { number: 8, state: "removed", did: "edited" },
    { number: 9, state: "removed", did: "no comment" },
  ])
  assert.equal(it.comments.length, 2)
  assert.match(it.comments[0].body, /This pull request was merged/)
  assert.match(it.comments[1].body, /Another pull request of this branch was merged/)
  for (const { body } of it.comments) assert.deepEqual(commands(body), [])

  // `preview` is not taken away, so only the merged one changes.
  const preview = { ...merged, head: { ...merged.head, ref: "preview" } }
  assert.deepEqual(targetOf({ name: "pull_request", event: { action: "closed", pull_request: preview }, repo }), {
    branch: "preview",
    number: 7,
  })
  const closed = pull({ state: "closed", merged: false })
  assert.deepEqual(targetOf({ name: "pull_request", event: { action: "closed", pull_request: closed }, repo }), opened)
})

test("a website that can't be reached for a moment", async () => {
  const it = world({ manifests: { [channel]: build(161) }, runs: { 161: one } })
  let asked = 0
  let waits = 0
  const answer = { failures: 2 }
  const { live } = web({
    wait: async () => void waits++,
    fetch: async (url) => {
      if (url.endsWith("/install.sh")) return new Response(`channel="${channel}"\n`)
      if (++asked === 1) throw new TypeError("fetch failed")
      return asked <= answer.failures ? new Response("", { status: 503 }) : new Response(`<html data-commit="${one}">`)
    },
  })
  it.site.live = live
  assert.equal((await it.update(opened))[0].state, "ready")
  assert.deepEqual([asked, waits], [3, 2])
  // And it gives up.
  asked = 0
  answer.failures = Infinity
  assert.equal((await it.update(opened))[0].state, "building")
  assert.equal(asked, 3)
})

test("closed without a merge keeps its comment until the branch is deleted", async () => {
  const it = world()
  await it.update(opened)
  it.prs = [pull({ state: "closed" })]
  assert.deepEqual(await it.update(opened), [])
  await it.update({ branch, removal: "deleted" })
  assert.match(it.comments[0].body, /The branch was deleted/)
  // And it can be opened again.
  it.prs = [pull()]
  await it.update(opened)
  assert.match(it.comments[0].body, /Preview: building/)
  assert.equal(it.comments.length, 1)
})

test("a removal never makes a comment", async () => {
  const it = world({ prs: [pull({ state: "closed", merged_at: "2027-01-02T00:00:00Z" }), pull({ number: 8 })] })
  await it.update({ branch, removal: "deleted" })
  await it.update({ branch, removal: "manual" })
  await it.update(opened)
  assert.deepEqual(it.calls, [])
  assert.deepEqual(await world({ prs: [] }).update({ branch, removal: "deleted" }), [])
})

test("the website of `preview` outlives its pull requests", async () => {
  const at = "preview-patch.smr.gg"
  const it = world({
    prs: [pull({}, { ref: "preview" })],
    manifests: { beta: build(166, "0.1.0") },
    runs: { 166: one },
    sites: { [at]: { commit: one, channel: "beta" } },
  })
  const target = { branch: "preview", number: 7 }
  await it.update(target)
  assert.match(it.comments[0].body, /Version `0\.1\.0-preview\.166`/)
  assert.doesNotMatch(it.comments[0].body, /expires/)
  assert.deepEqual(commands(it.comments[0].body), both(at))

  it.prs = [pull({ state: "closed", merged_at: "2027-01-02T00:00:00Z" }, { ref: "preview" })]
  await it.update(target)
  assert.match(it.comments[0].body, /stays up/)
  assert.doesNotMatch(it.comments[0].body, /removed/)
  assert.deepEqual(commands(it.comments[0].body), both(at))

  await it.update({ branch: "preview", removal: "deleted" })
  assert.match(it.comments[0].body, /Preview: removed/)
  assert.doesNotMatch(it.comments[0].body, /are gone/)
})

test("forks and `main` get nothing", async () => {
  const fork = { repo: { full_name: "someone/patch" } }
  for (const head of [fork, { repo: null }, { ref: "main" }]) {
    const it = world({ prs: [pull({}, head)] })
    await it.update({ branch: it.prs[0].head.ref, number: 7 })
    await it.update({ branch: it.prs[0].head.ref, deployed: true })
    assert.deepEqual(it.calls, [])
    assert.equal(targetOf({ name: "pull_request", event: { pull_request: it.prs[0] }, repo }), undefined)
  }
})

test("only the bot's own comment is edited", async () => {
  const quoted = { id: 1, number: 7, user: { login: "someone" }, body: `${MARKER}\nhello` }
  const other = { id: 2, number: 7, user: bot, body: "another workflow's" }
  const it = world({ comments: [quoted, other] })
  await it.update(opened)
  assert.deepEqual(it.calls, ["create"])
})

test("what a run is about", () => {
  const ref = `refs/heads/${branch}`
  const of = (name, event = {}, at = ref) => targetOf({ name, event, ref: at, repo })
  assert.deepEqual(of("pull_request", { pull_request: pull() }), { branch, number: 7 })
  assert.deepEqual(of("push"), deployed)
  assert.deepEqual(of("workflow_dispatch", { inputs: null }), deployed)
  assert.deepEqual(of("workflow_dispatch", { inputs: { remove: branch } }, "refs/heads/main"), { branch, removal: "manual" })
  assert.deepEqual(of("delete", { ref: branch, ref_type: "branch" }, "refs/heads/main"), { branch, removal: "deleted" })
  assert.ok(!of("delete", { ref: "v1", ref_type: "tag" }, "refs/heads/main"))
  assert.ok(!of("push", {}, "refs/heads/main"))
  assert.ok(!of("push", {}, "refs/tags/v1"))
})

test("GitHub's pages, and its refusals", async () => {
  const asked = []
  const fetch = async (url, { method, body }) => {
    asked.push([method, url, body])
    if (url.includes("/pulls/9")) return new Response("no", { status: 403 })
    if (url.includes("/runs?")) {
      return Response.json({
        workflow_runs: [
          { run_number: 5, head_sha: one, head_branch: branch, event: "push" },
          { run_number: 6, head_sha: one, head_branch: branch, event: "pull_request" },
        ],
      })
    }
    const page = Number(new URL(url).searchParams.get("page"))
    return Response.json(Array.from({ length: page === 1 ? 100 : 1 }, (_, id) => ({ id })))
  }
  const gh = github({ repo, token: "t", fetch })
  assert.equal((await gh.comments(7)).length, 101)
  await gh.pulls("a&b", "open")
  assert.match(asked.at(-1)[1], /pulls\?state=open&head=smrdotgg%3Aa%26b&per_page=100&page=2$/)
  assert.deepEqual((await gh.builds({ ref: branch, sha: one })).map((it) => it.run_number), [5])
  assert.deepEqual(await gh.builds({ ref: "other", sha: one }), [])
  await gh.edit(3, "hi")
  assert.deepEqual(asked.at(-1), ["PATCH", `https://api.github.com/repos/${repo}/issues/comments/3`, '{"body":"hi"}'])
  await assert.rejects(gh.pull(9), /403/)
})

test("what is published and deployed", async () => {
  const answers = {
    [`https://patch.smr.gg/release/desktop/${channel}.json`]: () => Response.json(build(1)),
    "https://patch.smr.gg/release/desktop/broken.json": () => new Response("", { status: 500 }),
    [`https://${host}/`]: () => new Response(`<html lang="en" data-commit="${one}">`),
    [`https://${host}/install.sh`]: () => new Response(`set -eu\nchannel="${channel}"\n`),
  }
  const site = web({
    wait: async () => {},
    fetch: async (url) => {
      if (url.includes("nowhere")) throw new TypeError("fetch failed")
      return answers[url]?.() ?? new Response("", { status: 404 })
    },
  })
  assert.equal((await site.manifest(channel)).version, "0.0.0-preview.1")
  assert.equal(await site.manifest("gone"), undefined)
  await assert.rejects(site.manifest("broken"), /500/)
  assert.deepEqual(await site.live(host), { commit: one, channel })
  assert.equal(await site.live("nowhere"), undefined)
})
