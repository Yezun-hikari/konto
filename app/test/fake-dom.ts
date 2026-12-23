// Just enough DOM to mount the screens in vitest (node): elements, address bar, forms. No layout, no parsing.
import { vi } from 'vitest';

type Listener = (e: { preventDefault(): void }) => unknown;
type Child = FakeElement | string;

export class FakeElement {
  attrs: Record<string, string> = {};
  children: Child[] = [];
  listeners: Record<string, Listener[]> = {};
  classList = { toggle: () => {}, add: () => {} };
  name = '';
  value = '';
  hidden = false;
  disabled = false;
  focused = false;
  constructor(public tag: string) {}
  get textContent(): string {
    return this.children.map((c) => (typeof c === 'string' ? c : c.textContent)).join(' ');
  }
  set textContent(t: string) {
    this.children = t ? [t] : [];
  }
  get childElementCount(): number {
    return this.children.filter((c) => typeof c !== 'string').length;
  }
  setAttribute(k: string, v: string): void {
    this.attrs[k] = v;
    if (k === 'name') this.name = v;
  }
  append(...c: Child[]): void {
    this.children.push(...c);
  }
  replaceChildren(...c: Child[]): void {
    this.children = c;
  }
  addEventListener(type: string, fn: Listener): void {
    (this.listeners[type] ??= []).push(fn);
  }
  /** Descendants with this tag name. */
  all(tag: string): FakeElement[] {
    return this.children.flatMap((c) => (typeof c === 'string' ? [] : [...(c.tag === tag ? [c] : []), ...c.all(tag)]));
  }
  querySelector(tag: string): FakeElement | null {
    return this.all(tag)[0] ?? null;
  }
  focus(): void {
    this.focused = 'tabindex' in this.attrs;
  }
  reset(): void {}
  /** Fills in the form's fields by name and submits it. */
  async submit(values: Record<string, string> = {}): Promise<void> {
    for (const input of this.all('input')) input.value = values[input.name] ?? '';
    await Promise.all(this.listeners.submit.map((fn) => fn({ preventDefault() {} })));
  }
}

/** Installs the globals; `hash` is the address the page is opened with. Returns the address bar. */
export function installDom(hash: string): { hash: string } {
  const address = {
    hash, origin: 'https://yezun.de', href: 'https://yezun.de/konto/', pathname: '/konto/', search: '',
    assign: vi.fn(), replace: vi.fn(),
  };
  const make = (_ns: string, tag = _ns) => new FakeElement(tag);
  vi.stubGlobal('location', address);
  vi.stubGlobal('history', {
    replaceState: (_s: unknown, _t: string, url: string) => (address.hash = url.includes('#') ? url.slice(url.indexOf('#')) : ''),
  });
  vi.stubGlobal('window', { addEventListener: () => {}, scrollTo: () => {} });
  vi.stubGlobal('document', { title: '', createElement: make, createElementNS: make, getElementById: () => null });
  vi.stubGlobal(
    'FormData',
    class {
      constructor(private form: FakeElement) {}
      *[Symbol.iterator]() {
        for (const i of this.form.all('input')) yield [i.name, i.value];
      }
    },
  );
  return address;
}
