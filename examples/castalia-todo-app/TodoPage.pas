unit TodoPage;

{ The single-page UI served at GET /. Plain HTML + fetch(); it only uses the JSON API.
  Each string literal below is one source line of the page. The HTML avoids
  apostrophes so no Pascal escaping is needed. }

interface

const
  TodoPageHtml =
    '<!doctype html>'#13#10 +
    '<meta charset="utf-8">'#13#10 +
    '<meta name="viewport" content="width=device-width, initial-scale=1">'#13#10 +
    '<title>Castalia TODO</title>'#13#10 +
    '<style>'#13#10 +
    '  body { font: 16px system-ui, sans-serif; max-width: 34rem; margin: 2rem auto; padding: 0 1rem; }'#13#10 +
    '  form, li { display: flex; gap: .5rem; align-items: center; }'#13#10 +
    '  input[type=text] { flex: 1; padding: .4rem; }'#13#10 +
    '  ul { list-style: none; padding: 0; }'#13#10 +
    '  li { padding: .3rem 0; border-bottom: 1px solid #ddd; }'#13#10 +
    '  li span { flex: 1; }'#13#10 +
    '  li.done span { text-decoration: line-through; opacity: .55; }'#13#10 +
    '  #err { color: #b00020; min-height: 1.2em; }'#13#10 +
    '</style>'#13#10 +
    '<h1>TODO</h1>'#13#10 +
    '<form id="add">'#13#10 +
    '  <input type="text" id="title" placeholder="What needs doing?" maxlength="200" required autofocus>'#13#10 +
    '  <button>Add</button>'#13#10 +
    '</form>'#13#10 +
    '<p id="err"></p>'#13#10 +
    '<ul id="list"></ul>'#13#10 +
    '<script>'#13#10 +
    'const API = "/api/todos";'#13#10 +
    'const list = document.getElementById("list");'#13#10 +
    'const err = document.getElementById("err");'#13#10 +
    ''#13#10 +
    'async function call(method, url, body) {'#13#10 +
    '  const res = await fetch(url, {'#13#10 +
    '    method,'#13#10 +
    '    headers: { "Content-Type": "application/json" },'#13#10 +
    '    body: body === undefined ? undefined : JSON.stringify(body)'#13#10 +
    '  });'#13#10 +
    '  if (res.status === 204) return null;'#13#10 +
    '  const json = await res.json().catch(() => ({}));'#13#10 +
    '  if (!res.ok) {'#13#10 +
    '    const fields = json.fields ? " (" + Object.entries(json.fields).map(e => e.join(" ")).join(", ") + ")" : "";'#13#10 +
    '    throw new Error((json.error || res.status) + fields);'#13#10 +
    '  }'#13#10 +
    '  return json;'#13#10 +
    '}'#13#10 +
    ''#13#10 +
    'function row(todo) {'#13#10 +
    '  const li = document.createElement("li");'#13#10 +
    '  if (todo.done) li.className = "done";'#13#10 +
    '  const box = document.createElement("input");'#13#10 +
    '  box.type = "checkbox";'#13#10 +
    '  box.checked = todo.done;'#13#10 +
    '  box.onchange = () => run(() => call("PATCH", API + "/" + todo.id, { done: box.checked }));'#13#10 +
    '  const text = document.createElement("span");'#13#10 +
    '  text.textContent = todo.title;'#13#10 +
    '  const del = document.createElement("button");'#13#10 +
    '  del.textContent = "Delete";'#13#10 +
    '  del.onclick = () => run(() => call("DELETE", API + "/" + todo.id));'#13#10 +
    '  li.append(box, text, del);'#13#10 +
    '  return li;'#13#10 +
    '}'#13#10 +
    ''#13#10 +
    'async function run(action) {'#13#10 +
    '  err.textContent = "";'#13#10 +
    '  try {'#13#10 +
    '    await action();'#13#10 +
    '    const json = await call("GET", API);'#13#10 +
    '    list.replaceChildren(...json.data.map(row));'#13#10 +
    '  } catch (e) {'#13#10 +
    '    err.textContent = e.message;'#13#10 +
    '  }'#13#10 +
    '}'#13#10 +
    ''#13#10 +
    'document.getElementById("add").onsubmit = ev => {'#13#10 +
    '  ev.preventDefault();'#13#10 +
    '  const input = document.getElementById("title");'#13#10 +
    '  run(async () => { await call("POST", API, { title: input.value }); input.value = ""; });'#13#10 +
    '};'#13#10 +
    'run(async () => {});'#13#10 +
    '</script>'#13#10;

implementation

end.
