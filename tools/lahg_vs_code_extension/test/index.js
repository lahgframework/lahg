// Runs inside VS Code, see run.js.
const assert = require('assert');
const fs = require('fs');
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
