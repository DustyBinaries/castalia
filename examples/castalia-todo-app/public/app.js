// the server puts the CSRF token in the page; every write must send it back
const csrf = document.querySelector('meta[name=csrf-token]').content;
const API = "/api/todos";
const list = document.getElementById("list");
const err = document.getElementById("err");

async function call(method, url, body) {
  const headers = { "Content-Type": "application/json" };
  if (method !== "GET") headers["X-CSRF-Token"] = csrf;   // the cookie alone is not enough
  const res = await fetch(url, {
    method,
    headers,
    body: body === undefined ? undefined : JSON.stringify(body)
  });
  if (res.status === 401) { location.href = "/login"; throw new Error("Signed out"); }
  if (res.status === 204) return null;
  const json = await res.json().catch(() => ({}));
  if (!res.ok) {
    const fields = json.fields ? " (" + Object.entries(json.fields).map(e => e.join(" ")).join(", ") + ")" : "";
    throw new Error((json.error || res.status) + fields);
  }
  return json;
}

function row(todo) {
  const li = document.createElement("li");
  if (todo.done) li.className = "done";
  const box = document.createElement("input");
  box.type = "checkbox";
  box.checked = todo.done;
  box.onchange = () => run(() => call("PATCH", API + "/" + todo.id, { done: box.checked }));
  const text = document.createElement("span");
  text.textContent = todo.title;
  const del = document.createElement("button");
  del.textContent = "Delete";
  del.onclick = () => run(() => call("DELETE", API + "/" + todo.id));
  li.append(box, text, del);
  return li;
}

async function run(action) {
  err.textContent = "";
  try {
    await action();
    const json = await call("GET", API);
    list.replaceChildren(...json.data.map(row));
  } catch (e) {
    err.textContent = e.message;
  }
}

document.getElementById("add").onsubmit = ev => {
  ev.preventDefault();
  const input = document.getElementById("title");
  run(async () => { await call("POST", API, { title: input.value }); input.value = ""; });
};
document.getElementById("logout").onclick = async () => {
  await call("POST", "/logout");
  location.href = "/login";
};
run(async () => {});
