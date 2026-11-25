export interface ColumnMeta {
  name: string;
  type: string;
  dataType: string;
  isPrimaryKey: boolean;
  isForeignKey: boolean;
  foreignKeyTarget?: {
    table: string;
    column: string;
  };
  isNullable: boolean;
  defaultValue?: string | null;
  description: string;
}

export interface RelationshipMeta {
  id: string;
  fromTable: string;
  fromColumn: string;
  toTable: string;
  toColumn: string;
  cardinality: '1:N' | 'N:1' | '1:1';
  label: string;
  explanation: string;
}

export type DomainCategory = 
  | 'pos'
  | 'accounting'
  | 'inventory'
  | 'identity'
  | 'purchasing'
  | 'audit';

export interface DomainInfo {
  id: DomainCategory;
  name: string;
  color: string;
  badgeClass: string;
  icon: string;
  description: string;
}

export interface TableMeta {
  tableName: string;
  friendlyName: string;
  domain: DomainCategory;
  domainLabel: string;
  domainColor: string;
  description: string;
  purpose: string;
  rowCount: number;
  columns: ColumnMeta[];
  primaryKey: string;
  foreignKeys: {
    column: string;
    targetTable: string;
    targetColumn: string;
    targetFriendlyName?: string;
  }[];
}

export interface SchemaGraph {
  tables: TableMeta[];
  relationships: RelationshipMeta[];
  domains: DomainInfo[];
  totalTables: number;
  totalRecords: number;
  lastUpdated: string;
}

export interface LearningJourneyStep {
  stepNumber: number;
  table: string;
  title: string;
  story: string;
  highlightColumns: string[];
  action: string;
  why: string;
}

export interface LearningJourney {
  id: string;
  title: string;
  shortTitle: string;
  description: string;
  icon: string;
  domain: DomainCategory;
  steps: LearningJourneyStep[];
}

export type ConnectionStatus = 'connected' | 'reconnecting' | 'offline';

export interface NodePosition {
  x: number;
  y: number;
}
