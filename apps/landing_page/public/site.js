// Adds a button to blocks of code that copies them. Pages work without it.
for (const block of document.querySelectorAll('.code')) {
  const source = block.querySelector('code');
  if (!source || !navigator.clipboard) continue;
  const button = document.createElement('button');
  const status = document.createElement('span');
  button.type = 'button';
  button.className = 'copy';
  button.textContent = 'Salin';
  button.setAttribute('aria-label', 'Salin kode');
  status.className = 'visually-hidden';
  status.setAttribute('role', 'status');
  let timer;
  const say = (text, spoken) => {
    button.textContent = text;
    status.textContent = spoken;
    clearTimeout(timer);
    timer = setTimeout(() => {
      button.textContent = 'Salin';
      status.textContent = '';
    }, 2000);
  };
  button.addEventListener('click', () => {
    navigator.clipboard.writeText(source.textContent.trimEnd()).then(
      () => say('Tersalin', 'Kode tersalin'),
      () => say('Gagal', 'Kode gagal disalin'),
    );
  });
  block.prepend(button, status);
}

// The list of pages is longer than most windows: show the current one.
const list = document.querySelector('.docs-nav');
const current = list?.querySelector('[aria-current]');
if (current && list.scrollHeight > list.clientHeight) {
  list.scrollTop = current.getBoundingClientRect().top -
      list.getBoundingClientRect().top - list.clientHeight / 2;
}
