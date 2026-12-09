// Stepped load for the board PoC (docs/server-poc.md). Run it through bin/board-load,
// which also samples the host and prints a verdict per step.
//
//   SCENARIO=users  LEVELS=100,500,1000,2000,4000  virtual users browsing with think time
//   SCENARIO=raw    LEVELS=1000,5000,10000         requests per second on ENDPOINT, no think time
//
// Every step is CLIMB seconds of climbing and HOLD seconds of steady load. Samples carry
// the step and its part (ramp, hold, settle); the thresholds judge each step's hold alone.
import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL = (__ENV.BASE_URL || 'http://127.0.0.1:8080').replace(/\/$/, '');
const SCENARIO = __ENV.SCENARIO || 'users';
const LEVELS = (__ENV.LEVELS || (SCENARIO === 'raw' ? '1000,5000,10000,20000' : '100,500,1000,2000,4000'))
  .split(',').filter((text) => text.length > 0).map(Number);
const CLIMB = Number(__ENV.CLIMB || 30);
const HOLD = Number(__ENV.HOLD || 60);
const SEEDED = Number(__ENV.SEEDED || 10000);
const ENDPOINT = __ENV.ENDPOINT || '/health';
const CREATE_SHARE = Number(__ENV.CREATE_SHARE || 0.1);
const ALLOW_HOSTS = ['127.0.0.1', 'localhost', ...(__ENV.ALLOW_HOSTS || '').split(',').filter((h) => h.length > 0)];

const host = BASE_URL.replace(/^https?:\/\//, '').split(/[/:]/)[0];
if (!ALLOW_HOSTS.includes(host)) throw new Error(`refusing target ${host}: not loopback or in ALLOW_HOSTS`);
if (!['users', 'raw'].includes(SCENARIO)) throw new Error(`unknown SCENARIO ${SCENARIO}`);
if (!LEVELS.every((level, i) => Number.isInteger(level) && level > 0 && (i === 0 || level > LEVELS[i - 1]))) {
  throw new Error('LEVELS must be increasing positive integers');
}

const steps = LEVELS.map((target, i) => {
  const start = i * (CLIMB + HOLD);
  return { label: `${SCENARIO}${target}`, target, start, holdStart: start + CLIMB, end: start + CLIMB + HOLD };
});
const total = steps[steps.length - 1].end;

function tags(epoch) {
  const elapsed = (Date.now() - epoch) / 1000;
  for (const step of steps) {
    if (elapsed < step.start || elapsed >= step.end) continue;
    const part = elapsed < step.holdStart ? 'ramp' : elapsed >= step.holdStart + 15 && elapsed < step.end - 10 ? 'hold' : 'settle';
    return { step: step.label, part };
  }
  return { step: 'after', part: 'settle' };
}

const stages = [];
for (const step of steps) stages.push({ duration: `${CLIMB}s`, target: step.target }, { duration: `${HOLD}s`, target: step.target });

const scenarios = {};
if (SCENARIO === 'users') {
  scenarios.users = { executor: 'ramping-vus', exec: 'user', startVUs: 0, stages, gracefulStop: '5s', gracefulRampDown: '5s' };
} else {
  const maxVUs = Number(__ENV.MAX_VUS || 2000);
  scenarios.raw = {
    executor: 'ramping-arrival-rate', exec: 'raw', startRate: 0, timeUnit: '1s', stages,
    preAllocatedVUs: Math.min(maxVUs, 200), maxVUs, gracefulStop: '5s',
  };
}

// A step passes below 500 ms p95 and 1% errors; a step far past that stops the run.
const thresholds = {};
for (const step of steps) {
  thresholds[`http_req_duration{step:${step.label},part:hold}`] = [
    'p(95)<500', { threshold: 'p(95)<3000', abortOnFail: true, delayAbortEval: `${step.holdStart + 30}s` },
  ];
  thresholds[`http_req_failed{step:${step.label},part:hold}`] = ['rate<0.01'];
  thresholds[`http_reqs{step:${step.label},part:hold}`] = ['count>=0'];
}

export const options = {
  scenarios,
  thresholds,
  summaryTrendStats: ['avg', 'min', 'med', 'p(90)', 'p(95)', 'p(99)', 'max'],
  discardResponseBodies: SCENARIO === 'raw',
  noConnectionReuse: false,
  userAgent: 'road-board-load',
};

export function setup() {
  // A raw run against a fixed path checks that path, so other servers (the MummyNG hello) can be loaded too.
  const probe = SCENARIO === "raw" && !ENDPOINT.includes(":id") ? ENDPOINT : "/health";
  const res = http.get(`${BASE_URL}${probe}`);
  if (res.status !== 200) throw new Error(`${BASE_URL}${probe} returned ${res.status}`);
  return { epoch: Date.now(), steps, total };
}

const think = (min, max) => sleep(min + Math.random() * (max - min));
const pick = () => 1 + Math.floor(Math.random() * SEEDED);

export function user(data) {
  const get = (path, name) => http.get(`${BASE_URL}${path}`, { tags: { ...tags(data.epoch), name } });
  let res = get('/', 'index');
  check(res, { 'index 200': (r) => r.status === 200 });
  think(1, 3);
  const id = pick();
  res = get(`/posts/${id}`, 'show');
  check(res, { 'show 200': (r) => r.status === 200 });
  think(1, 3);
  res = get(`/api/posts/${id}`, 'api');
  check(res, { 'api 200': (r) => r.status === 200 });
  think(1, 2);
  if (Math.random() < CREATE_SHARE) {
    res = http.post(`${BASE_URL}/posts`, { title: `Load ${__VU}-${__ITER}`, body: 'Posted by the k6 users scenario.' },
      { tags: { ...tags(data.epoch), name: 'create' } });
    check(res, { 'create lands on the post': (r) => r.status === 200 && r.url.includes('/posts/') });
  }
}

export function raw(data) {
  const path = ENDPOINT.includes(':id') ? ENDPOINT.replace(':id', String(pick())) : ENDPOINT;
  const res = http.get(`${BASE_URL}${path}`, { tags: { ...tags(data.epoch), name: ENDPOINT } });
  check(res, { 'status 200': (r) => r.status === 200 });
}

export function handleSummary(summary) {
  const out = { stdout: `k6 finished; summary written to ${__ENV.SUMMARY || 'stdout'}\n` };
  if (__ENV.SUMMARY) out[__ENV.SUMMARY] = JSON.stringify(summary);
  else out.stdout = JSON.stringify(summary);
  return out;
}
