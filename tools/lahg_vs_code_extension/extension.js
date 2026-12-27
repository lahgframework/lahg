// Connects VS Code to the lahg command: to "lahg language-server", which knows
// everything an editor shows about a .lah file, and to the commands one runs
// while working on a project. What this extension knows itself is how to color
// the text, its snippets, and when to close a tag.
const fs = require('fs');
const path = require('path');
const vscode = require('vscode');
const { LanguageClient, State } = require('vscode-languageclient/node');
const { openedBy } = require('./lib/tags');

const install = 'https://github.com/lahgframework/lahg/tree/master/packages/lahg_cli#installation';

let client;
let output;
let status;

const settings = () => vscode.workspace.getConfiguration('lahg');
const commandPath = () => settings().get('path') || 'lahg';

// ---------------------------------------------------------------------------
// The language server
// ---------------------------------------------------------------------------

async function start() {
  if (client) return;
  // The command is run, so a folder nobody vouched for does not get to.
  if (!vscode.workspace.isTrusted) return show('off', 'This workspace is not trusted, so the lahg command is not run.');
  if (!settings().get('languageServer.enabled')) return show('off', 'The language server is turned off in the settings.');
  const command = commandPath();
  // "dart install" puts a batch file on the PATH of Windows, which only a
  // shell can run.
  const shell = process.platform === 'win32';
  const starting = new LanguageClient(
    'lahg',
    'Lahg',
    {
      command: shell ? `"${command}"` : command,
      args: ['language-server'],
      options: { shell },
    },
    { documentSelector: [{ scheme: 'file', language: 'lahg' }], outputChannel: output },
  );
  client = starting;
  show('starting', 'The language server is starting.');
  starting.onDidChangeState(({ newState }) => {
    if (client !== starting) return;
    if (newState === State.Running) {
      show('running', `"${command}" checks .lah files.`, starting.initializeResult?.serverInfo?.version);
    } else if (newState === State.Stopped) {
      show('failed', 'The language server has stopped. The output says why.');
    }
  });
  try {
    await starting.start();
  } catch (error) {
    output.appendLine(`Cannot run "${command} language-server": ${error}`);
    if (client !== starting) return;
    client = undefined;
    show('failed', `"${command}" cannot be run.`);
    offerHelp(command);
  }
}

async function offerHelp(command) {
  const choice = await vscode.window.showWarningMessage(
    `"${command}" cannot be run, so .lah files get colors and snippets only. Install the lahg command, or set "lahg.path". If you just installed it, close all windows of VS Code and open it again.`,
    'How to install',
    'Settings',
  );
  if (choice === 'How to install') vscode.env.openExternal(vscode.Uri.parse(install));
  if (choice === 'Settings') vscode.commands.executeCommand('workbench.action.openSettings', 'lahg.path');
}

async function stop() {
  const stopping = client;
  client = undefined;
  // One that never started cannot be stopped.
  if (stopping?.isRunning()) await stopping.stop();
}

async function restart() {
  await stop();
  await start();
}

// ---------------------------------------------------------------------------
// The status bar
// ---------------------------------------------------------------------------

const looks = {
  off: '$(circle-slash) Lahg',
  starting: '$(sync~spin) Lahg',
  running: '$(check) Lahg',
  failed: '$(warning) Lahg',
};

function show(state, text, version) {
  status.state = state;
  status.version = version;
  status.item.text = looks[state] + (version ? ` ${version}` : '');
  status.item.tooltip = `${text}\nClick for commands.`;
  status.item.backgroundColor =
    state === 'failed' ? new vscode.ThemeColor('statusBarItem.warningBackground') : undefined;
}

/** Only where it says something: next to a .lah file. */
function showOrHide() {
  if (vscode.window.activeTextEditor?.document.languageId === 'lahg') status.item.show();
  else status.item.hide();
}

// ---------------------------------------------------------------------------
// Commands
// ---------------------------------------------------------------------------

const commands = {
  'lahg.dev': { arguments: ['dev'], label: '$(play) Start Development Server', detail: 'lahg dev', background: true },
  'lahg.build': { arguments: ['build'], label: '$(package) Build for Production', detail: 'lahg build' },
  'lahg.analyze': { arguments: ['analyze'], label: '$(search) Check All Pages', detail: 'lahg analyze' },
  'lahg.doctor': { arguments: ['doctor'], label: '$(pulse) Check Installation and Project', detail: 'lahg doctor' },
};

/** The nearest folder with a pubspec.yaml, above the open file or in the workspace. */
function projectFolder() {
  const folders = vscode.workspace.workspaceFolders ?? [];
  const uri = vscode.window.activeTextEditor?.document.uri;
  const own = uri?.scheme === 'file' ? vscode.workspace.getWorkspaceFolder(uri) : undefined;
  if (own) {
    for (let folder = path.dirname(uri.fsPath); ; folder = path.dirname(folder)) {
      if (fs.existsSync(path.join(folder, 'pubspec.yaml'))) return { folder, workspace: own };
      if (folder === own.uri.fsPath || folder === path.dirname(folder)) break;
    }
  }
  const workspace =
    own ?? folders.find((folder) => fs.existsSync(path.join(folder.uri.fsPath, 'pubspec.yaml'))) ?? folders[0];
  return workspace && { folder: workspace.uri.fsPath, workspace };
}

function taskFor(id) {
  const project = projectFolder();
  if (!project) return undefined;
  const { arguments: rest, detail, background } = commands[id];
  const task = new vscode.Task(
    { type: 'lahg', command: rest[0], folder: project.folder },
    project.workspace,
    `${detail} (${path.basename(project.folder)})`,
    'Lahg',
    // Quoted by VS Code, for the shell that is used.
    new vscode.ShellExecution({ value: commandPath(), quoting: vscode.ShellQuoting.Strong }, rest, {
      cwd: project.folder,
    }),
    [],
  );
  task.isBackground = background ?? false;
  task.presentationOptions = { reveal: vscode.TaskRevealKind.Always, panel: vscode.TaskPanelKind.Dedicated };
  return task;
}

async function run(id) {
  if (!vscode.workspace.isTrusted) {
    vscode.window.showWarningMessage('This workspace is not trusted, so the lahg command is not run.');
    return;
  }
  const task = taskFor(id);
  if (!task) {
    vscode.window.showWarningMessage('Open the folder of a Lahg project first.');
    return;
  }
  return vscode.tasks.executeTask(task);
}

async function menu() {
  const entries = [
    ...Object.entries(commands).map(([id, { label, detail }]) => ({ label, description: detail, id })),
    { label: '$(refresh) Restart Language Server', id: 'lahg.restartLanguageServer' },
    { label: '$(output) Show Output', id: 'lahg.showOutput' },
  ];
  const title = status.version ? `Lahg ${status.version}` : 'Lahg';
  const choice = await vscode.window.showQuickPick(entries, { title });
  if (choice) return vscode.commands.executeCommand(choice.id);
}

// ---------------------------------------------------------------------------
// Closing tags
// ---------------------------------------------------------------------------

/** Adds "</b>" after a "<b>" that was just typed. */
function closeTag({ document, contentChanges, reason }) {
  const editor = vscode.window.activeTextEditor;
  if (
    document.languageId !== 'lahg' ||
    editor?.document !== document ||
    editor.selections.length !== 1 ||
    reason !== undefined || // Undo and redo type nothing.
    contentChanges.length !== 1 ||
    contentChanges[0].text !== '>' ||
    contentChanges[0].rangeLength !== 0 ||
    !vscode.workspace.getConfiguration('lahg', document).get('autoClosingTags')
  ) {
    return;
  }
  const at = contentChanges[0].range.start.translate(0, 1);
  const from = document.positionAt(Math.max(0, document.offsetAt(at) - 4000));
  const name = openedBy(document.getText(new vscode.Range(from, at)));
  if (name === null) return;
  const closing = `</${name}>`;
  const rest = document.lineAt(at).text.slice(at.character);
  if (rest.startsWith(closing)) return;
  return editor.insertSnippet(new vscode.SnippetString(`$0${closing}`), at, {
    undoStopBefore: false,
    undoStopAfter: true,
  });
}

function activate(context) {
  output = vscode.window.createOutputChannel('Lahg');
  status = { item: vscode.window.createStatusBarItem('lahg.status', vscode.StatusBarAlignment.Right, 100) };
  status.item.name = 'Lahg';
  status.item.command = 'lahg.menu';
  showOrHide();
  context.subscriptions.push(
    output,
    status.item,
    ...Object.keys(commands).map((id) => vscode.commands.registerCommand(id, () => run(id))),
    vscode.commands.registerCommand('lahg.restartLanguageServer', restart),
    vscode.commands.registerCommand('lahg.showOutput', () => output.show()),
    vscode.commands.registerCommand('lahg.menu', menu),
    vscode.window.onDidChangeActiveTextEditor(showOrHide),
    vscode.workspace.onDidOpenTextDocument(showOrHide),
    vscode.workspace.onDidChangeTextDocument(closeTag),
    vscode.workspace.onDidGrantWorkspaceTrust(start),
    vscode.workspace.onDidChangeConfiguration((event) => {
      if (event.affectsConfiguration('lahg.path') || event.affectsConfiguration('lahg.languageServer')) return restart();
    }),
  );
  start();
  // For the tests.
  return { status, taskFor };
}

module.exports = { activate, deactivate: stop };
