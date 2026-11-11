export type InvoiceStatus = 'PAID' | 'PENDING' | 'OVERDUE' | 'REFUNDED' | 'VOID';

export interface SaaSInvoiceItem {
  description: string;
  quantity: number;
  unitPriceBHD: number;
  totalBHD: number;
}

export interface SaaSInvoice {
  id: string;
  invoiceNumber: string; // e.g. "APX-INV-2026-0104"
  tenantId: string;
  tenantName: string;
  tenantCrNumber: string;
  tenantVatNumber: string;
  issueDate: string;
  dueDate: string;
  paidAt?: string;
  status: InvoiceStatus;
  subtotalBHD: number;
  vatRate: number; // 0.10 for 10% Bahrain VAT
  vatAmountBHD: number;
  totalBHD: number;
  billingCycle: 'MONTHLY' | 'ANNUAL';
  planName: string;
  paymentMethod?: 'BENEFIT_PAY' | 'CREDIT_CARD' | 'BANK_TRANSFER';
  paymentReference?: string;
  items: SaaSInvoiceItem[];
  notes?: string;
}
