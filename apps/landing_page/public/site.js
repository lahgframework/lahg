// The list of pages is longer than most windows: show the current one.
const list = document.querySelector('.docs-nav');
const current = list?.querySelector('[aria-current]');
if (current && list.scrollHeight > list.clientHeight) {
  list.scrollTop = current.getBoundingClientRect().top -
      list.getBoundingClientRect().top - list.clientHeight / 2;
}
