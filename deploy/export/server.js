import http from 'node:http';
import { URL } from 'node:url';
import { captureReportWithPlaywright } from './captureReports.mjs';

const PORT = Number(process.env.PORT || 3000);

const FRONTEND_BASE_URL = (
  process.env.FRONTEND_BASE_URL || 'http://web/territorios'
).replace(/\/+$/, '');

const REPORTS = {
  sintese: {
    route: '/relatorio/sintese',
    fileBase: 'relatorio_sintese'
  },
  ativos: {
    route: '/relatorio/ativos',
    fileBase: 'relatorio_ativos'
  },
  cursos: {
    route: '/relatorio/cursos',
    fileBase: 'relatorio_ensino'
  },
  cadeias: {
    route: '/relatorio/cadeias',
    fileBase: 'relatorio_cadeias'
  }
};

let exportInProgress = false;

function sendJson(res, status, payload) {
  const body = Buffer.from(JSON.stringify(payload));

  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Content-Length': body.length,
    'Cache-Control': 'no-store',
    'X-Content-Type-Options': 'nosniff'
  });

  res.end(body);
}

const server = http.createServer(async (req, res) => {
  let requestUrl;

  try {
    requestUrl = new URL(req.url || '/', 'http://localhost');
  } catch {
    return sendJson(res, 400, { error: 'URL inválida' });
  }

  if (requestUrl.pathname === '/healthz') {
    res.writeHead(200, {
      'Content-Type': 'text/plain',
      'Cache-Control': 'no-store'
    });
    return res.end('ok\n');
  }

  const isPdf = requestUrl.pathname === '/api/export-pdf';
  const isPng = requestUrl.pathname === '/api/export-png';

  if (!isPdf && !isPng) {
    return sendJson(res, 404, { error: 'Endpoint não encontrado' });
  }

  if (req.method !== 'GET') {
    res.setHeader('Allow', 'GET');
    return sendJson(res, 405, { error: 'Method not allowed' });
  }

  if (exportInProgress) {
    res.setHeader('Retry-After', '5');
    return sendJson(res, 503, {
      error: 'Outra exportação está em andamento. Tente novamente.'
    });
  }

  const requestedType = requestUrl.searchParams.get('type') || 'sintese';
  const type = requestedType === 'municipios'
    ? 'sintese'
    : requestedType;

  const report = REPORTS[type] || REPORTS.sintese;

  const territorio = requestUrl.searchParams.get('territorio') || 'bahia';

  if (territorio.length > 160 || /[\u0000-\u001f]/.test(territorio)) {
    return sendJson(res, 400, { error: 'Território inválido' });
  }

  const modo = requestUrl.searchParams.get('modo') === 'semiarido'
    ? 'semiarido'
    : 'normal';

  const theme = requestUrl.searchParams.get('theme') === 'dark'
    ? 'dark'
    : 'light';

  const params = new URLSearchParams({
    territorio,
    modo,
    theme
  });

  const route = `${report.route}?${params.toString()}`;

  const format = isPdf ? 'pdf' : 'png';
  const filename = `${report.fileBase}_${modo}_${theme}.${format}`;

  exportInProgress = true;
  const startedAt = Date.now();

  try {
    console.log(`[Export] Iniciando ${format.toUpperCase()}: ${route}`);

    const result = await captureReportWithPlaywright({
      route,
      baseUrl: FRONTEND_BASE_URL,
      theme,
      deviceScaleFactor: 2
    });

    const buffer = isPdf ? result.pdfBuffer : result.pngBuffer;

    if (!Buffer.isBuffer(buffer) || buffer.length === 0) {
      throw new Error('O mecanismo de captura retornou um arquivo vazio.');
    }

    const contentType = isPdf ? 'application/pdf' : 'image/png';

    console.log(
      `[Export] ${filename} gerado: ${buffer.length} bytes em ${Date.now() - startedAt}ms`
    );

    res.writeHead(200, {
      'Content-Type': contentType,
      'Content-Length': buffer.length,
      'Content-Disposition': `attachment; filename="${filename}"`,
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff'
    });

    res.end(buffer);
  } catch (error) {
    console.error('[Export] Erro:', error);

    sendJson(res, 500, {
      error: error instanceof Error
        ? error.message
        : 'Erro ao gerar arquivo'
    });
  } finally {
    exportInProgress = false;
  }
});

server.requestTimeout = 180000;
server.headersTimeout = 15000;
server.keepAliveTimeout = 5000;

server.listen(PORT, '0.0.0.0', () => {
  console.log(`[Export] Serviço iniciado na porta ${PORT}`);
  console.log(`[Export] Frontend interno: ${FRONTEND_BASE_URL}`);
});