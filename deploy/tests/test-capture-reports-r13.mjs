import assert from 'node:assert/strict';
import { captureReportWithPlaywright } from '../export/captureReports.mjs';

const VALID_1X1_PNG = Buffer.from(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  'base64'
);

function makeMockBrowser({ dataReady = 'true', pageErrors = [], waitThrows = false } = {}) {
  let contextClosed = false;
  let browserClosed = false;
  const page = {
    _handlers: {},
    on(evt, fn) { this._handlers[evt] = fn; },
    async setViewportSize() {},
    async goto() {
      for (const msg of pageErrors) {
        if (this._handlers.pageerror) this._handlers.pageerror(new Error(msg));
      }
    },
    async evaluate() {
      return { readyAttr: dataReady, hasSpinner: false, snippet: 'Carregando dados...' };
    },
    async waitForSelector() {},
    async waitForFunction() {
      if (waitThrows) throw new Error('Timed out waiting for function');
    },
    async addStyleTag() {},
    async waitForTimeout() {},
    url() { return 'http://mock/territorios/relatorio/sintese'; },
    locator() {
      return {
        screenshot: async () => VALID_1X1_PNG
      };
    }
  };
  const context = {
    async newPage() { return page; },
    async close() { contextClosed = true; }
  };
  const browser = {
    async newContext() { return context; },
    async close() { browserClosed = true; },
    get _state() { return { contextClosed, browserClosed }; }
  };
  return browser;
}

// 1. Success case
{
  const b = makeMockBrowser({ dataReady: 'true' });
  const res = await captureReportWithPlaywright({ route: '/relatorio/sintese', browserInstance: b });
  assert.ok(Buffer.isBuffer(res.pngBuffer) && res.pngBuffer.equals(VALID_1X1_PNG));
  assert.ok(Buffer.isBuffer(res.pdfBuffer) && res.pdfBuffer.length > 100);
  assert.equal(b._state.contextClosed, true);
  assert.equal(b._state.browserClosed, false);
  console.log('PASS_CAPTURE_REPORTS_SUCCESS');
}

// 2. Data-load timeout must throw explicit error and STILL close context
{
  const b = makeMockBrowser({ dataReady: 'false', waitThrows: true });
  await assert.rejects(
    () => captureReportWithPlaywright({ route: '/relatorio/sintese', browserInstance: b, dataTimeoutMs: 500 }),
    /Timeout \(500ms\) aguardando dados completos do relatório/
  );
  assert.equal(b._state.contextClosed, true);
  console.log('PASS_CAPTURE_REPORTS_TIMEOUT_THROWS_AND_CLOSES_CONTEXT');
}

// 3. Page runtime error must throw explicit error and close context
{
  const b = makeMockBrowser({ dataReady: 'true', pageErrors: ['ReferenceError: supabase is undefined'] });
  await assert.rejects(
    () => captureReportWithPlaywright({ route: '/relatorio/sintese', browserInstance: b }),
    /Erros de execução na página/
  );
  assert.equal(b._state.contextClosed, true);
  console.log('PASS_CAPTURE_REPORTS_PAGEERROR_THROWS_AND_CLOSES_CONTEXT');
}
