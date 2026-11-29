import Decimal from 'decimal.js';
import { BadRequestError } from '../../core/errors/app.error.js';
import { BHDDecimal } from '../../core/math/decimal.util.js';

export const MAX_STATEMENT_LINES = 1000;

export interface ParsedStatementLine {
  id?: string;
  transactionDate: Date;
  reference: string | null;
  description: string | null;
  /** Signed bank movement: + = deposit / GL 1020 Debit, - = withdrawal / GL 1020 Credit */
  amount: Decimal;
}

/**
 * Parses a decimal monetary token into a 3-decimal BHDDecimal, stripping commas & currency codes.
 */
function parseMoneyToken(raw: string, lineNumber: number): Decimal {
  const cleaned = raw
    .trim()
    .replace(/\b(BHD|BD|USD|SAR|AED)\b/gi, '')
    .replace(/[,\s$]/g, '')
    .replace(/^\((.+)\)$/, '-$1');

  if (!cleaned || !/^[+-]?\d+(\.\d+)?$/.test(cleaned)) {
    throw new BadRequestError(`Statement line ${lineNumber}: invalid amount "${raw.trim()}".`);
  }
  return BHDDecimal.roundBHD(new Decimal(cleaned));
}

/**
 * Parses YYYY-MM-DD, DD/MM/YYYY, MM/DD/YYYY or OFX YYYYMMDD[HHMMSS...] into a UTC Date.
 */
function parseStatementDate(raw: string, lineNumber: number): Date {
  const s = raw.trim();
  if (!s) {
    throw new BadRequestError(`Statement line ${lineNumber}: missing transaction date.`);
  }

  // OFX format: YYYYMMDD...
  const ofxMatch = /^(\d{4})(\d{2})(\d{2})/.exec(s);
  if (ofxMatch && !s.includes('-') && !s.includes('/')) {
    const [, y, m, d] = ofxMatch;
    const dt = new Date(Date.UTC(Number(y), Number(m) - 1, Number(d)));
    if (!Number.isNaN(dt.getTime())) return dt;
  }

  // ISO YYYY-MM-DD or YYYY/MM/DD
  const isoMatch = /^(\d{4})[-/](\d{1,2})[-/](\d{1,2})/.exec(s);
  if (isoMatch) {
    const [, y, m, d] = isoMatch;
    const dt = new Date(Date.UTC(Number(y), Number(m) - 1, Number(d)));
    if (!Number.isNaN(dt.getTime())) return dt;
  }

  // Bahrain/UK DD/MM/YYYY or DD-MM-YYYY
  const dmyMatch = /^(\d{1,2})[-/](\d{1,2})[-/](\d{4})$/.exec(s);
  if (dmyMatch) {
    const first = Number(dmyMatch[1]);
    const second = Number(dmyMatch[2]);
    const year = Number(dmyMatch[3]);
    const day = first > 12 ? first : first;
    const month = second > 12 ? first : second;
    const resolvedDay = second > 12 ? second : day;
    const dt = new Date(Date.UTC(year, month - 1, resolvedDay));
    if (!Number.isNaN(dt.getTime())) return dt;
  }

  const parsed = new Date(s);
  if (Number.isNaN(parsed.getTime())) {
    throw new BadRequestError(`Statement line ${lineNumber}: unrecognized date format "${s}".`);
  }
  return new Date(Date.UTC(parsed.getUTCFullYear(), parsed.getUTCMonth(), parsed.getUTCDate()));
}

/**
 * Splits a single CSV row honoring RFC 4180 double-quoted fields and escaped quotes ("").
 */
function splitCsvRow(line: string): string[] {
  const result: string[] = [];
  let current = '';
  let inQuotes = false;

  for (let i = 0; i < line.length; i++) {
    const ch = line[i];
    if (ch === '"') {
      if (inQuotes && line[i + 1] === '"') {
        current += '"';
        i++;
      } else {
        inQuotes = !inQuotes;
      }
    } else if (ch === ',' && !inQuotes) {
      result.push(current.trim());
      current = '';
    } else {
      current += ch;
    }
  }
  result.push(current.trim());
  return result;
}

/**
 * Parses bank CSV statements supporting signed `amount` or split `debit`/`credit` (`withdrawal`/`deposit`) columns.
 */
export function parseCsvStatement(content: string): ParsedStatementLine[] {
  const rawLines = content
    .replace(/^\uFEFF/, '')
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l.length > 0);

  if (rawLines.length < 2) {
    throw new BadRequestError('CSV statement must include a header row and at least one transaction row.');
  }
  if (rawLines.length - 1 > MAX_STATEMENT_LINES) {
    throw new BadRequestError(`CSV statement exceeds the maximum limit of ${MAX_STATEMENT_LINES} lines per upload.`);
  }

  const headers = splitCsvRow(rawLines[0]).map((h) => h.toLowerCase().replace(/\s+/g, ' ').trim());

  const findCol = (candidates: string[]) => {
    // Prefer exact header match first; use word-boundary checks for short tokens like "cr"/"dr"
    const exactIdx = headers.findIndex((h) => candidates.some((c) => h === c));
    if (exactIdx !== -1) return exactIdx;
    return headers.findIndex((h) =>
      candidates.some((c) => {
        if (c.length <= 3) {
          return new RegExp(`(^|[^a-z])${c}([^a-z]|$)`).test(h);
        }
        return h.includes(c);
      })
    );
  };

  const dateCol = findCol(['transaction date', 'tx date', 'value date', 'posting date', 'date']);
  const refCol = findCol(['reference', 'ref', 'cheque', 'check', 'fitid', 'doc']);
  const descCol = findCol(['description', 'narration', 'memo', 'particulars', 'details', 'payee', 'name']);
  const amountCol = findCol(['signed amount', 'net amount', 'amount']);
  const depositCol = findCol(['credit', 'deposit', 'inflow', 'cr']);
  const withdrawalCol = findCol(['debit', 'withdrawal', 'outflow', 'dr']);
  const typeCol = findCol(['type', 'dr/cr', 'drcr']);

  if (dateCol === -1) {
    throw new BadRequestError('CSV header is missing a Date column (e.g. Date, Transaction Date, Value Date).');
  }
  if (amountCol === -1 && depositCol === -1 && withdrawalCol === -1) {
    throw new BadRequestError(
      'CSV header must include an Amount column or Debit/Credit (Withdrawal/Deposit) columns.'
    );
  }

  const parsed: ParsedStatementLine[] = [];
  for (let i = 1; i < rawLines.length; i++) {
    const row = splitCsvRow(rawLines[i]);
    const lineNum = i + 1;
    const transactionDate = parseStatementDate(row[dateCol] ?? '', lineNum);
    const reference = refCol !== -1 && row[refCol] ? row[refCol].slice(0, 120) : null;
    const description = descCol !== -1 && row[descCol] ? row[descCol].slice(0, 255) : null;

    let amount: Decimal;
    if (amountCol !== -1 && row[amountCol]) {
      amount = parseMoneyToken(row[amountCol], lineNum);
      if (typeCol !== -1 && row[typeCol]) {
        const marker = row[typeCol].trim().toUpperCase();
        if (marker === 'DR' || marker === 'DEBIT' || marker === 'WITHDRAWAL') {
          amount = amount.abs().neg();
        } else if (marker === 'CR' || marker === 'CREDIT' || marker === 'DEPOSIT') {
          amount = amount.abs();
        }
      }
    } else {
      const creditVal =
        depositCol !== -1 && row[depositCol] ? parseMoneyToken(row[depositCol], lineNum).abs() : new Decimal(0);
      const debitVal =
        withdrawalCol !== -1 && row[withdrawalCol] ? parseMoneyToken(row[withdrawalCol], lineNum).abs() : new Decimal(0);
      amount = BHDDecimal.roundBHD(creditVal.sub(debitVal));
    }

    if (amount.isZero()) {
      throw new BadRequestError(`Statement line ${lineNum}: transaction amount cannot be 0.000.`);
    }

    parsed.push({ transactionDate, reference, description, amount });
  }

  return parsed;
}

/**
 * Extracts `<TAG>value` from a single OFX/QFX `<STMTTRN>` block.
 */
function extractOfxTag(block: string, tag: string): string | null {
  const regex = new RegExp(`<${tag}>([^<\\r\\n]+)`, 'i');
  const match = regex.exec(block);
  return match ? match[1].trim() : null;
}

/**
 * Parses SGML or XML OFX/QFX bank statement `<STMTTRN>` records.
 */
export function parseOfxStatement(content: string): ParsedStatementLine[] {
  const blocks: string[] = [];
  const blockRegex = /<STMTTRN>([\s\S]*?)(?:<\/STMTTRN>|(?=<STMTTRN>)|(?=<\/BANKTRANLIST>))/gi;
  let match: RegExpExecArray | null;
  while ((match = blockRegex.exec(content)) !== null) {
    blocks.push(match[1]);
    if (blocks.length > MAX_STATEMENT_LINES) {
      throw new BadRequestError(`OFX statement exceeds the maximum limit of ${MAX_STATEMENT_LINES} transactions.`);
    }
  }

  if (blocks.length === 0) {
    throw new BadRequestError('OFX statement does not contain any valid <STMTTRN> transaction blocks.');
  }

  return blocks.map((block, index) => {
    const lineNum = index + 1;
    const rawDate = extractOfxTag(block, 'DTPOSTED') ?? '';
    const rawAmt = extractOfxTag(block, 'TRNAMT') ?? '';
    const fitId = extractOfxTag(block, 'FITID') ?? extractOfxTag(block, 'CHECKNUM');
    const name = extractOfxTag(block, 'NAME');
    const memo = extractOfxTag(block, 'MEMO');

    const transactionDate = parseStatementDate(rawDate, lineNum);
    const amount = parseMoneyToken(rawAmt, lineNum);
    if (amount.isZero()) {
      throw new BadRequestError(`OFX transaction #${lineNum}: TRNAMT cannot be zero.`);
    }

    const combinedDesc = [name, memo].filter(Boolean).join(' - ').slice(0, 255) || null;
    return {
      transactionDate,
      reference: fitId ? fitId.slice(0, 120) : null,
      description: combinedDesc,
      amount,
    };
  });
}

/**
 * Auto-detects or applies explicit CSV/OFX format to parse bank statement content.
 */
export function parseStatementContent(
  rawContent: string,
  format: 'CSV' | 'OFX' | 'AUTO' = 'AUTO'
): ParsedStatementLine[] {
  const trimmed = rawContent.trim();
  if (!trimmed) {
    throw new BadRequestError('Statement content cannot be empty.');
  }

  const detectedFormat =
    format === 'AUTO'
      ? trimmed.toUpperCase().includes('<OFX>') || trimmed.toUpperCase().includes('<STMTTRN>')
        ? 'OFX'
        : 'CSV'
      : format;

  return detectedFormat === 'OFX' ? parseOfxStatement(trimmed) : parseCsvStatement(trimmed);
}
