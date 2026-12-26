// Connects VS Code to "lahg language-server". Everything an editor shows
// about a .lah file comes from there, and so from the lahg compiler; the only
// thing this extension knows itself is how to color the text.
const vscode = require('vscode');
const { LanguageClient } = require('vscode-languageclient/node');

const install = 'https://github.com/lahgframework/lahg/tree/master/packages/lahg_cli#installation';

let client;
let output;

async function start() {
  // The command is run, so a folder nobody vouched for does not get to.
  if (client || !vscode.workspace.isTrusted) return;
  const settings = vscode.workspace.getConfiguration('lahg');
  if (!settings.get('languageServer.enabled')) return;
  const command = settings.get('path') || 'lahg';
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
  try {
    await starting.start();
  } catch (error) {
    if (client === starting) client = undefined;
    output.appendLine(`Cannot run "${command} language-server": ${error}`);
    const choice = await vscode.window.showWarningMessage(
      `"${command}" cannot be run, so .lah files get colors only. Install the lahg command, or set "lahg.path".`,
      'How to install',
      'Settings',
    );
    if (choice === 'How to install') vscode.env.openExternal(vscode.Uri.parse(install));
    if (choice === 'Settings') vscode.commands.executeCommand('workbench.action.openSettings', 'lahg.path');
  }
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

function activate(context) {
  output = vscode.window.createOutputChannel('Lahg');
  context.subscriptions.push(
    output,
    vscode.commands.registerCommand('lahg.restartLanguageServer', restart),
    vscode.workspace.onDidGrantWorkspaceTrust(start),
    vscode.workspace.onDidChangeConfiguration((event) => {
      if (event.affectsConfiguration('lahg')) return restart();
    }),
  );
  return start();
}

module.exports = { activate, deactivate: stop };
