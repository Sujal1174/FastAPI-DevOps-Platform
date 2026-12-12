import http from "k6/http";
import { check, sleep } from "k6";

// Kept under the API rate limits (30 writes/min, 60 reads/min per IP),
// otherwise 429s show up as failed requests.
export const options = {
  stages: [
    { duration: "20s", target: 2 },
    { duration: "40s", target: 2 },
    { duration: "10s", target: 0 },
  ],
  thresholds: {
    http_req_duration: ["p(95)<500"],
    http_req_failed: ["rate<0.01"],
    checks: ["rate==1"],
  },
};

const BASE_URL = __ENV.BASE_URL || "http://localhost:8000";

export function setup() {
  const username = `loadtest-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`;
  const password = `local-${Math.random().toString(36).slice(2)}-${Date.now()}`;
  const register = http.post(`${BASE_URL}/auth/register`, JSON.stringify({
    username,
    password,
  }), { headers: { "Content-Type": "application/json" } });
  if (!check(register, { "register 201": (r) => r.status === 201 })) {
    throw new Error("load test registration failed");
  }

  const login = http.post(`${BASE_URL}/auth/token`,
    `username=${encodeURIComponent(username)}&password=${encodeURIComponent(password)}`,
    { headers: { "Content-Type": "application/x-www-form-urlencoded" } }
  );
  if (!check(login, { "login 200": (r) => r.status === 200 })) {
    throw new Error("load test login failed");
  }

  const token = login.json("access_token");
  if (!token) throw new Error("load test access token missing");
  return { token, username };
}

export default function (data) {
  const headers = {
    Authorization: `Bearer ${data.token}`,
    "Content-Type": "application/json",
  };

  const health = http.get(`${BASE_URL}/health`);
  check(health, { "health 200": (r) => r.status === 200 });

  const list = http.get(`${BASE_URL}/items`, { headers });
  check(list, { "items 200": (r) => r.status === 200 });

  const create = http.post(`${BASE_URL}/items`,
    JSON.stringify({ name: `${data.username}-item-${__VU}-${__ITER}`, description: "load test" }),
    { headers }
  );
  check(create, { "create 201": (r) => r.status === 201 });

  sleep(5);
}
