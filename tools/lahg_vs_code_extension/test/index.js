// Runs inside VS Code, see run.js.
const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vscode = require('vscode');

async function until(what, check) {
  for (const deadline = Date.now() + 30000; Date.now() < deadline; ) {
    const value = await check();
    if (value) return value;
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
  throw new Error(`never happened: ${what}`);
}

async function test() {
  const folder = vscode.workspace.workspaceFolders[0].uri;
  const uri = vscode.Uri.joinPath(folder, 'views/index.lah');
  const document = await vscode.workspace.openTextDocument(uri);
  await vscode.window.showTextDocument(document);
  assert.equal(document.languageId, 'lahg');

  const [problem] = await until('a diagnostic', () => {
    const all = vscode.languages.getDiagnostics(uri);
    return all.length && all;
  });
  assert.match(problem.message, /missing/);
  assert.equal(problem.range.start.line, 3);

  const execute = (command, ...rest) => vscode.commands.executeCommand(command, uri, ...rest);
  const [target] = await execute('vscode.executeDefinitionProvider', new vscode.Position(3, 9));
  assert.match((target.targetUri ?? target.uri).path, /components\/card\.lah$/);

  const hovers = await execute('vscode.executeHoverProvider', new vscode.Position(3, 9));
  const said = hovers.flatMap((hover) => hover.contents).map((text) => text.value).join();
  assert.match(said, /function Card\(/);

  const completions = await execute('vscode.executeCompletionItemProvider', new vscode.Position(3, 9));
  const labels = completions.items.map((item) => item.label.label ?? item.label);
  assert(labels.includes('Card'), labels.join());

  const symbols = await execute('vscode.executeDocumentSymbolProvider');
  assert(symbols.some((symbol) => symbol.name === 'Home'));

  await vscode.commands.executeCommand('editor.action.formatDocument');
  assert.match(document.getText(), /^ {2}return <Card/m);

  // Unsaved text counts, and what is fixed is no longer reported.
  const edit = new vscode.WorkspaceEdit();
  const at = document.getText().indexOf('missing');
  edit.replace(uri, new vscode.Range(document.positionAt(at), document.positionAt(at + 7)), "'a'");
  await vscode.workspace.applyEdit(edit);
  await until('no diagnostics', () => vscode.languages.getDiagnostics(uri).length === 0);
  await document.save();

  await testStatus();
  await testCommands();
  await testSnippets(folder);
  await testTags(folder);
  await testEmmet(folder);
  await testPicking(folder);
}

/** The status bar says which version really runs. */
async function testStatus() {
  const { status } = vscode.extensions.getExtension('lahg.lahg-vscode-extension').exports;
  assert.equal(status.state, 'running');
  assert.match(status.version, /^\d+\.\d+\.\d+/);
  assert(status.item.text.includes(status.version), status.item.text);

  await vscode.commands.executeCommand('lahg.restartLanguageServer');
  assert.equal(status.state, 'running');

  const settings = vscode.workspace.getConfiguration('lahg');
  await settings.update('languageServer.enabled', false, vscode.ConfigurationTarget.Global);
  await until('turned off', () => status.state === 'off');
  await settings.update('languageServer.enabled', undefined, vscode.ConfigurationTarget.Global);
  await until('running again', () => status.state === 'running');
}

/** Opens a new file of the project with [text], with the cursor in place of "|". */
async function open(folder, name, text) {
  const uri = vscode.Uri.joinPath(folder, 'views', name);
  const at = text.indexOf('|');
  await vscode.workspace.fs.writeFile(uri, Buffer.from(text.replace('|', '')));
  const document = await vscode.workspace.openTextDocument(uri);
  const editor = await vscode.window.showTextDocument(document);
  const position = document.positionAt(at);
  editor.selection = new vscode.Selection(position, position);
  return { uri, document, editor };
}

/** Every snippet is something lahg accepts. */
async function testSnippets(folder) {
  const { snippets } = vscode.extensions.getExtension('lahg.lahg-vscode-extension').packageJSON.contributes;
  const all = JSON.parse(fs.readFileSync(path.join(__dirname, '..', snippets[0].path), 'utf8'));
  const frame = {
    top: '|\n\nfunction Page() {\n  return <main />;\n}\n\nexport default Page;\n',
    state: 'function Page(props, cycle) {\n  |\n  return <main />;\n}\n\nexport default Page;\n',
    field:
      "function Page(props, cycle) {\n  const value = cycle.state('');\n  return <main>|</main>;\n}\n\nexport default Page;\n",
    cycle:
      'function Page(props, cycle) {\n  const note = cycle.state(null);\n  const isRunning = cycle.state(true);\n  |\n' +
      '  return <main>{note.value}{isRunning.value}</main>;\n}\n\nexport default Page;\n',
    markup:
      "function Page({ items }) {\n  const [value, setValue] = useState('');\n  const [answer, setAnswer] = useState('');\n" +
      '  const [problem, setProblem] = useState(null);\n' +
      '  return <main>{items}{value}{answer}{problem}|</main>;\n}\n\nexport default Page;\n',
  };
  const places = {
    'Page or component': '|',
    'Address of a page': frame.top,
    Stylesheet: frame.top,
    State: frame.state,
    'Shared state': frame.state,
    'Kept state': frame.state,
    'State with a setter': frame.state,
    'Text field with state': frame.field,
    Query: frame.state,
    Action: frame.state,
    Element: frame.cycle,
    'Key for the whole page': frame.cycle,
    'After a while': frame.cycle,
    'Again and again': frame.cycle,
    Navigate: 'function Page(props, cycle) {\n  return <button onClick={() => |}>a</button>;\n}\n\nexport default Page;\n',
  };
  for (const [i, [name, { body }]] of Object.entries(all).entries()) {
    const file = `snippet-page${i}`;
    await vscode.workspace.fs.writeFile(vscode.Uri.joinPath(folder, `views/${file}.css`), Buffer.from('a {}'));
    const { uri, document, editor } = await open(folder, `${file}.lah`, places[name] ?? frame.markup);
    await editor.insertSnippet(new vscode.SnippetString([body].flat().join('\n')));
    // What repeats a field in another form follows when the field is left.
    for (let field = 0; field < 6; field++) await vscode.commands.executeCommand('jumpToNextSnippetPlaceholder');
    // These end where a handler goes, which cannot be empty.
    if (body.includes?.('() => $0')) await vscode.commands.executeCommand('type', { text: 'note.value = 1' });
    if (name === 'Page or component') assert.match(document.getText(), /function SnippetPage0\([\s\S]*default SnippetPage0;/);
    if (name === 'State') assert(document.getText().includes("const value = cycle.state('');"), document.getText());
    if (name === 'State with a setter') assert(document.getText().includes("const [value, setValue] = useState('');"), document.getText());
    if (name === 'Text field with state') assert(document.getText().includes('onInput={(e) => value.value = e.target.value}'), document.getText());
    // Something wrong on purpose shows that this text was checked.
    const end = document.positionAt(document.getText().length);
    const wrong = new vscode.WorkspaceEdit();
    wrong.insert(uri, end, '\nconst wrong = neverDeclared;\n');
    await vscode.workspace.applyEdit(wrong);
    const problems = await until(`${name} is checked`, () => {
      const found = vscode.languages.getDiagnostics(uri);
      return found.some((problem) => problem.message.includes('neverDeclared')) && found;
    });
    assert.deepEqual(
      problems.map((problem) => problem.message).filter((message) => !message.includes('neverDeclared')),
      [],
      `${name}:\n${document.getText()}`,
    );
    await document.save();
    await vscode.commands.executeCommand('workbench.action.closeActiveEditor');
  }
}

async function testTags(folder) {
  const type = (text) => vscode.commands.executeCommand('type', { text });
  const { document, editor } = await open(folder, 'tags.lah', 'const a = |;\n');
  await type('<b');
  await type('>');
  await until('a closing tag', () => document.getText().startsWith('const a = <b></b>;'));
  await type('x');
  assert.equal(document.lineAt(0).text, 'const a = <b>x</b>;');
  await editor.edit((edit) => edit.replace(new vscode.Range(0, 0, 0, 100), 'const a = <b></b>;'));
  editor.selection = new vscode.Selection(0, 13, 0, 13);
  await type('\n');
  assert.equal(document.getText().replace(/\r/g, ''), 'const a = <b>\n  \n</b>;\n');
  assert.equal(editor.selection.active.line, 1);

  await editor.edit((edit) => edit.replace(new vscode.Range(0, 0, 3, 0), 'const f = (a) ='));
  await vscode.commands.executeCommand('cursorBottom');
  await type('>');
  await new Promise((resolve) => setTimeout(resolve, 200));
  assert.equal(document.getText(), 'const f = (a) =>');
  await document.save();
}

async function testEmmet(folder) {
  const { uri, document } = await open(folder, 'emmet.lah', 'const a = (\n  p.note|\n);\n');
  const list = await until('an abbreviation', async () => {
    const found = await vscode.commands.executeCommand('vscode.executeCompletionItemProvider', uri, new vscode.Position(1, 8));
    return found.items.filter((item) => `${item.documentation?.value ?? item.documentation}`.includes('className'));
  });
  assert(list.length > 0);
  await document.save();
}

/** Picking a tag writes what it needs, and the import of a component. */
async function testPicking(folder) {
  const pick = async (document, written) => {
    await until(`"${written}"`, async () => {
      await vscode.commands.executeCommand('editor.action.triggerSuggest');
      await new Promise((resolve) => setTimeout(resolve, 500));
      await vscode.commands.executeCommand('acceptSelectedSuggestion');
      return document.getText().includes(written);
    });
  };
  const write = (text) => vscode.commands.executeCommand('type', { text });
  const image = await open(folder, 'image.lah', 'const a = (\n  <img|\n);\n');
  await pick(image.document, '<img src="" alt="" />');
  await write('/a.png');
  await vscode.commands.executeCommand('jumpToNextSnippetPlaceholder');
  await write('A');
  assert.equal(image.document.getText().replace(/\r/g, ''), 'const a = (\n  <img src="/a.png" alt="A" />\n);\n');
  await image.document.save();

  const card = await open(folder, 'picked.lah', 'const a = (\n  <Car|\n);\n');
  await pick(card.document, '<Card');
  await until('the import', () => card.document.getText().startsWith("import Card from '../components/card.lah';"));
  await card.document.save();

  // A name with a dot is replaced as a whole.
  const query = await open(folder, 'query.lah', "const a = (cycle) => cycle.query('tasks.li|');\n");
  await pick(query.document, "cycle.query('tasks.list')");
  await query.document.save();
}

/** Commands run in the folder of the open file's project. */
async function testCommands() {
  const { taskFor } = vscode.extensions.getExtension('lahg.lahg-vscode-extension').exports;
  for (const id of ['dev', 'build', 'analyze', 'doctor']) assert(taskFor(`lahg.${id}`), id);
  const folder = vscode.workspace.workspaceFolders[0].uri.fsPath;
  assert.equal(taskFor('lahg.analyze').execution.options.cwd, folder);
  const ended = new Promise((resolve) => {
    const listener = vscode.tasks.onDidEndTaskProcess((event) => {
      if (event.execution.task.source !== 'Lahg') return;
      listener.dispose();
      resolve(event.exitCode);
    });
  });
  await vscode.commands.executeCommand('lahg.analyze');
  assert.equal(await ended, 0);
}

exports.run = async () => {
  let result = 'passed';
  try {
    await test();
  } catch (error) {
    result = `${error.stack}`;
  }
  fs.writeFileSync(process.env.LAHG_TEST_RESULT, result);
  if (result !== 'passed') throw new Error(result);
};
