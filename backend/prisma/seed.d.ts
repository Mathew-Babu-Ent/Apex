export declare const SYSTEM_PERMISSIONS: {
    key: string;
    category: string;
    label: string;
    description: string;
}[];
export declare const STANDARD_BAHRAIN_ACCOUNTS: ({
    code: string;
    name: string;
    category: "ASSET";
    normalBalance: "DEBIT";
    isSystem: boolean;
} | {
    code: string;
    name: string;
    category: "LIABILITY";
    normalBalance: "CREDIT";
    isSystem: boolean;
} | {
    code: string;
    name: string;
    category: "EQUITY";
    normalBalance: "CREDIT";
    isSystem: boolean;
} | {
    code: string;
    name: string;
    category: "REVENUE";
    normalBalance: "CREDIT";
    isSystem: boolean;
} | {
    code: string;
    name: string;
    category: "EXPENSE";
    normalBalance: "DEBIT";
    isSystem: boolean;
})[];
