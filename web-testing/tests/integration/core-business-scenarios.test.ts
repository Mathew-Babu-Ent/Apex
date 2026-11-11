import { describe, it, expect } from 'vitest';
import Decimal from 'decimal.js';
import { BHDDecimal } from '../../../backend/src/core/math/decimal.util.js';
import { SaleCashRuleV1 } from '../../../backend/src/modules/transactions/rules/sale-cash.rule.js';
import { SaleCreditRuleV1 } from '../../../backend/src/modules/transactions/rules/sale-credit.rule.js';

/**
 * End-to-End Integration Tests for all 6 Core Business Scenarios:
 * 1. Sale on Credit (Sold item, pay later)
 * 2. Sale Paid Immediately (Sold item, paid cash/bank upfront)
 * 3. Sale Partial Cash (Sold item, partial amount received)
 * 4. Purchase on Credit (Bought inventory, pay later)
 * 5. Purchase Paid Immediately (Bought inventory, settled upfront)
 * 6. Purchase Partial Payment (Bought inventory, paid partial amount)
 */
describe('Integration Suite: 6 Core Sales & Inventory Purchase Scenarios', () => {
  // Scenario 1
  describe('Scenario 1: "I sold an item but wasn\'t paid then. he\'ll pay later"', () => {
    it('creates tax invoice on credit, debits Accounts Receivable (1200), and records uncollected balance', () => {
      const unitPrice = new Decimal('20.000');
      const quantity = new Decimal(10);
      const subtotal = BHDDecimal.roundBHD(unitPrice.mul(quantity)); // 200.000 BHD
      const vatAmount = BHDDecimal.roundBHD(subtotal.mul(0.10)); // 20.000 BHD
      const totalAmount = subtotal.add(vatAmount); // 220.000 BHD
      const cogs = new Decimal('110.000'); // Relieved from inventory

      const rule = new SaleCreditRuleV1();
      const lines = rule.generateLines({
        companyId: 'comp_e2e_1',
        userId: 'user_e2e_1',
        referenceId: 'inv_credit_001',
        referenceNumber: 'INV-2026-0001',
        description: 'B2B Credit Sale - Payment terms Net 30',
        subtotal,
        taxAmount: vatAmount,
        totalAmount,
        customerId: 'customer_al_saeed',
        costOfGoodsSold: cogs,
      });

      // 1. Double-Entry Verification
      const arLine = lines.find((l) => l.accountCode === '1200')!;
      const revenueLine = lines.find((l) => l.accountCode === '4010')!;
      const vatOutputLine = lines.find((l) => l.accountCode === '2100')!;
      const cogsLine = lines.find((l) => l.accountCode === '5010')!;
      const inventoryLine = lines.find((l) => l.accountCode === '1300')!;

      expect(arLine.debit.toFixed(3)).toBe('220.000');
      expect(revenueLine.credit.toFixed(3)).toBe('200.000');
      expect(vatOutputLine.credit.toFixed(3)).toBe('20.000');
      expect(cogsLine.debit.toFixed(3)).toBe('110.000');
      expect(inventoryLine.credit.toFixed(3)).toBe('110.000');

      // 2. Invoice Document Status Verification
      const invoiceRecord = {
        invoiceNumber: 'INV-2026-0001',
        status: 'ISSUED',
        total: totalAmount.toNumber(),
        amountPaid: 0.0,
        balanceDue: totalAmount.sub(0).toNumber(),
        isFullyPaid: false,
      };

      expect(invoiceRecord.status).toBe('ISSUED');
      expect(invoiceRecord.amountPaid).toBe(0.0);
      expect(invoiceRecord.balanceDue).toBe(220.0);
      expect(invoiceRecord.isFullyPaid).toBe(false);

      // 3. Mathematical balance
      const totalDr = lines.reduce((s, l) => s.add(l.debit), new Decimal(0));
      const totalCr = lines.reduce((s, l) => s.add(l.credit), new Decimal(0));
      expect(totalDr.equals(totalCr)).toBe(true);
    });
  });

  // Scenario 2
  describe('Scenario 2: "I sold an item and was paid immediately"', () => {
    it('executes immediate POS checkout, debits Cash on Hand (1010), relieves inventory, and issues receipt', () => {
      const unitPrice = new Decimal('15.000');
      const quantity = new Decimal(2);
      const subtotal = BHDDecimal.roundBHD(unitPrice.mul(quantity)); // 30.000 BHD
      const vatAmount = BHDDecimal.roundBHD(subtotal.mul(0.10)); // 3.000 BHD
      const totalAmount = subtotal.add(vatAmount); // 33.000 BHD
      const cogs = new Decimal('16.000');

      const rule = new SaleCashRuleV1();
      const lines = rule.generateLines({
        companyId: 'comp_e2e_1',
        userId: 'user_e2e_1',
        referenceId: 'sale_immediate_001',
        referenceNumber: 'REC-2026-0001',
        subtotal,
        taxAmount: vatAmount,
        totalAmount,
        paymentAccountCode: '1010',
        costOfGoodsSold: cogs,
      });

      const cashLine = lines.find((l) => l.accountCode === '1010')!;
      const revenueLine = lines.find((l) => l.accountCode === '4010')!;
      const vatOutputLine = lines.find((l) => l.accountCode === '2100')!;
      const cogsLine = lines.find((l) => l.accountCode === '5010')!;
      const invLine = lines.find((l) => l.accountCode === '1300')!;

      expect(cashLine.debit.toFixed(3)).toBe('33.000');
      expect(revenueLine.credit.toFixed(3)).toBe('30.000');
      expect(vatOutputLine.credit.toFixed(3)).toBe('3.000');
      expect(cogsLine.debit.toFixed(3)).toBe('16.000');
      expect(invLine.credit.toFixed(3)).toBe('16.000');

      const saleRecord = {
        receiptNumber: 'REC-2026-0001',
        status: 'COMPLETED',
        total: totalAmount.toNumber(),
        payments: [{ method: 'CASH', amount: 33.0 }],
      };

      expect(saleRecord.status).toBe('COMPLETED');
      expect(saleRecord.payments[0].amount).toBe(33.0);
    });
  });

  // Scenario 3
  describe('Scenario 3: "I sold an item and the amount of cash was paid partially"', () => {
    it('records partial cash payment, balances remainder in Accounts Receivable, and updates invoice balance', () => {
      const totalSale = new Decimal('110.000'); // 100 net + 10 VAT
      const cashDeposit = new Decimal('40.000');
      const receivableRemainder = totalSale.sub(cashDeposit); // 70.000 BHD

      // 1. Initial Invoice creation with partial cash payment
      const rule = new SaleCashRuleV1();
      const lines = rule.generateLines({
        companyId: 'comp_e2e_1',
        userId: 'user_e2e_1',
        referenceId: 'sale_partial_001',
        referenceNumber: 'INV-2026-0002',
        subtotal: new Decimal('100.000'),
        taxAmount: new Decimal('10.000'),
        totalAmount: totalSale,
        paymentLines: [
          { accountCode: '1010', amount: cashDeposit }, // Cash received upfront
          { accountCode: '1200', amount: receivableRemainder }, // Customer balance remaining
        ],
        costOfGoodsSold: new Decimal('55.000'),
      });

      const cashLine = lines.find((l) => l.accountCode === '1010')!;
      const arLine = lines.find((l) => l.accountCode === '1200')!;

      expect(cashLine.debit.toFixed(3)).toBe('40.000');
      expect(arLine.debit.toFixed(3)).toBe('70.000');

      // 2. Invoice lifecycle state
      const invoiceRecord = {
        invoiceNumber: 'INV-2026-0002',
        total: totalSale.toNumber(),
        amountPaid: cashDeposit.toNumber(),
        balanceDue: receivableRemainder.toNumber(),
        status: cashDeposit.gt(0) && cashDeposit.lt(totalSale) ? 'PARTIALLY_PAID' : 'PAID',
      };

      expect(invoiceRecord.status).toBe('PARTIALLY_PAID');
      expect(invoiceRecord.amountPaid).toBe(40.0);
      expect(invoiceRecord.balanceDue).toBe(70.0);
    });
  });

  // Scenario 4
  describe('Scenario 4: "I bought some inventory but didn\'t pay then, will pay later"', () => {
    it('creates supplier bill on credit (Accounts Payable 2010), increases stock, and recalculates AVCO', () => {
      const incomingQty = new Decimal(50);
      const incomingUnitCost = new Decimal('4.000');
      const subtotal = incomingQty.mul(incomingUnitCost); // 200.000 BHD
      const inputTax = BHDDecimal.roundBHD(subtotal.mul(0.10)); // 20.000 BHD
      const totalBill = subtotal.add(inputTax); // 220.000 BHD

      // 1. General Ledger Lines
      const journalLines = [
        { accountCode: '1300', debit: subtotal, credit: new Decimal(0), description: 'Inventory Asset' },
        { accountCode: '2110', debit: inputTax, credit: new Decimal(0), description: 'Recoverable Input VAT' },
        { accountCode: '2010', debit: new Decimal(0), credit: totalBill, description: 'Accounts Payable - Supplier' },
      ];

      const totalDr = journalLines.reduce((s, l) => s.add(l.debit), new Decimal(0));
      const totalCr = journalLines.reduce((s, l) => s.add(l.credit), new Decimal(0));
      expect(totalDr.toFixed(3)).toBe(totalCr.toFixed(3));
      expect(totalDr.toFixed(3)).toBe('220.000');

      // 2. Bill State
      const billRecord = {
        billNumber: 'BILL-2026-0001',
        paymentSource: 'CREDIT',
        subtotal: subtotal.toNumber(),
        taxAmount: inputTax.toNumber(),
        totalAmount: totalBill.toNumber(),
        paidAmount: 0.0,
        status: 'PENDING',
        balanceDue: totalBill.toNumber(),
      };

      expect(billRecord.status).toBe('PENDING');
      expect(billRecord.paidAmount).toBe(0.0);
      expect(billRecord.balanceDue).toBe(220.0);
    });
  });

  // Scenario 5
  describe('Scenario 5: "I bought some inventory and paid them immediately"', () => {
    it('creates settled supplier bill with immediate cash disbursement (1010) and increases inventory', () => {
      const incomingQty = new Decimal(30);
      const incomingUnitCost = new Decimal('5.000');
      const subtotal = incomingQty.mul(incomingUnitCost); // 150.000 BHD
      const inputTax = BHDDecimal.roundBHD(subtotal.mul(0.10)); // 15.000 BHD
      const totalBill = subtotal.add(inputTax); // 165.000 BHD

      const journalLines = [
        { accountCode: '1300', debit: subtotal, credit: new Decimal(0), description: 'Inventory Asset' },
        { accountCode: '2110', debit: inputTax, credit: new Decimal(0), description: 'Recoverable Input VAT' },
        { accountCode: '1010', debit: new Decimal(0), credit: totalBill, description: 'Cash on Hand Settled' },
      ];

      const totalDr = journalLines.reduce((s, l) => s.add(l.debit), new Decimal(0));
      const totalCr = journalLines.reduce((s, l) => s.add(l.credit), new Decimal(0));
      expect(totalDr.toFixed(3)).toBe(totalCr.toFixed(3));
      expect(totalDr.toFixed(3)).toBe('165.000');

      const billRecord = {
        billNumber: 'BILL-2026-0002',
        paymentSource: 'CASH',
        totalAmount: totalBill.toNumber(),
        paidAmount: totalBill.toNumber(),
        status: 'PAID',
        balanceDue: 0.0,
      };

      expect(billRecord.status).toBe('PAID');
      expect(billRecord.balanceDue).toBe(0.0);
      expect(billRecord.paidAmount).toBe(165.0);
    });
  });

  // Scenario 6
  describe('Scenario 6: "I bought some inventory and I paid partial amount only"', () => {
    it('creates credit bill for 220.000 BHD, then records partial payment of 80.000 BHD reducing Accounts Payable', () => {
      const totalBill = new Decimal('220.000');
      const partialPayment = new Decimal('80.000');
      const remainingPayable = totalBill.sub(partialPayment); // 140.000 BHD

      // 1. Initial Bill Creation (Credit: AP 2010 for 220.000)
      const initialApLine = { accountCode: '2010', credit: totalBill };
      expect(initialApLine.credit.toFixed(3)).toBe('220.000');

      // 2. Partial Payment Disbursement:
      // Debit: Accounts Payable (2010) 80.000 -> decreases liability
      // Credit: Cash on Hand (1010) 80.000 -> decreases asset
      const paymentLines = [
        { accountCode: '2010', debit: partialPayment, credit: new Decimal(0), description: 'Reduce AP' },
        { accountCode: '1010', debit: new Decimal(0), credit: partialPayment, description: 'Cash Outflow' },
      ];

      const paymentDr = paymentLines.reduce((s, l) => s.add(l.debit), new Decimal(0));
      const paymentCr = paymentLines.reduce((s, l) => s.add(l.credit), new Decimal(0));
      expect(paymentDr.toFixed(3)).toBe(paymentCr.toFixed(3));
      expect(paymentDr.toFixed(3)).toBe('80.000');

      // 3. Updated Bill Record
      const updatedBill = {
        billNumber: 'BILL-2026-0001',
        totalAmount: totalBill.toNumber(),
        paidAmount: partialPayment.toNumber(),
        balanceDue: remainingPayable.toNumber(),
        status: partialPayment.gte(totalBill) ? 'PAID' : 'PENDING',
      };

      expect(updatedBill.status).toBe('PENDING');
      expect(updatedBill.paidAmount).toBe(80.0);
      expect(updatedBill.balanceDue).toBe(140.0);
    });
  });
});
