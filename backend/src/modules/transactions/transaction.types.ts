import Decimal from 'decimal.js';

export interface AccountMapping {
  CASH: string; // 1010
  BANK: string; // 1020
  PETTY_CASH: string; // 1030
  RECEIVABLES: string; // 1200
  INVENTORY: string; // 1300
  PAYABLES: string; // 2010
  VAT_OUTPUT: string; // 2100 (10% Payable to NBR)
  VAT_INPUT: string; // 2110 (Recoverable)
  SALES_REVENUE: string; // 4010
  SERVICE_REVENUE: string; // 4020
  COGS: string; // 5010
}

export interface JournalLineDraft {
  accountCode: string;
  debit: Decimal;
  credit: Decimal;
  description?: string;
  partyId?: string;
  partyLedgerId?: string;
}

export type TransactionEventType =
  | 'SALE_CASH'
  | 'SALE_CREDIT'
  | 'SALE_REFUND'
  | 'EXPENSE_PAYMENT'
  | 'CREDIT_NOTE'
  | 'VENDOR_CREDIT';

export interface BaseEventPayload {
  companyId: string;
  userId: string;
  referenceId: string;
  referenceNumber: string;
  description: string;
}

export interface SaleCashEventPayload extends BaseEventPayload {
  subtotal: Decimal; // Pre-tax sales amount
  taxAmount: Decimal; // 10% Bahrain VAT
  totalAmount: Decimal; // Gross received (Cash/Card)
  costOfGoodsSold?: Decimal; // Inventory relief amount (AVCO)
  paymentAccountCode?: string; // 1010 for Cash, 1020 for Bank/Card
  paymentLines?: { accountCode: string; amount: Decimal; partyId?: string }[]; // Split payments (e.g. 1010 Cash + 1020 Bank)
  partyId?: string;
}

export interface SaleCreditEventPayload extends BaseEventPayload {
  subtotal: Decimal;
  taxAmount: Decimal;
  totalAmount: Decimal;
  costOfGoodsSold?: Decimal;
  customerId: string;
  partyId?: string;
}

export interface SaleRefundEventPayload extends BaseEventPayload {
  subtotal: Decimal;
  taxAmount: Decimal;
  totalAmount: Decimal;
  costOfGoodsSold?: Decimal;
  refundAccountCode?: string; // 1010 Cash, 1020 Bank
}

export interface ExpenseEventPayload extends BaseEventPayload {
  expenseAccountCode: string; // e.g. 6010 Rent, 6020 Salaries
  amount: Decimal;
  taxAmount?: Decimal; // Input VAT recoverable if applicable
  totalAmount: Decimal;
  paymentAccountCode?: string; // 1010 Cash, 1020 Bank
}

export interface CreditNoteEventPayload extends BaseEventPayload {
  subtotal: Decimal;
  taxAmount: Decimal;
  totalAmount: Decimal;
  costOfGoodsSold?: Decimal; // Inventory asset restored when restockItems is enabled
  customerId?: string;
  partyId?: string;
}

export interface VendorCreditEventPayload extends BaseEventPayload {
  subtotal: Decimal;
  taxAmount: Decimal;
  totalAmount: Decimal;
  creditAccountCode?: string; // 1300 Inventory (if reducing stock) or 5010 / 6xxx expense account
  supplierId: string;
  partyId?: string;
}
