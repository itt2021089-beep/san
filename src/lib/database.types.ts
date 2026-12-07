export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  graphql_public: {
    Tables: {
      [_ in never]: never
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      graphql: {
        Args: {
          extensions?: Json
          operationName?: string
          query?: string
          variables?: Json
        }
        Returns: Json
      }
    }
    Enums: {
      [_ in never]: never
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
  public: {
    Tables: {
      accessory_types: {
        Row: {
          id: number
          is_active: boolean
          name: string
          organization_id: number
          stock_item_id: number | null
        }
        ComputedFields: never
        Insert: {
          id?: never
          is_active?: boolean
          name: string
          organization_id?: number
          stock_item_id?: number | null
        }
        Update: {
          id?: never
          is_active?: boolean
          name?: string
          organization_id?: number
          stock_item_id?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "accessory_types_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "accessory_types_stock_item_id_fkey"
            columns: ["organization_id", "stock_item_id"]
            isOneToOne: false
            referencedRelation: "stock_items"
            referencedColumns: ["organization_id", "id"]
          },
        ]
      }
      asset_accessories: {
        Row: {
          accessory_type_id: number
          asset_id: string
          organization_id: number
        }
        ComputedFields: never
        Insert: {
          accessory_type_id: number
          asset_id: string
          organization_id?: number
        }
        Update: {
          accessory_type_id?: number
          asset_id?: string
          organization_id?: number
        }
        Relationships: [
          {
            foreignKeyName: "asset_accessories_accessory_type_id_fkey"
            columns: ["organization_id", "accessory_type_id"]
            isOneToOne: false
            referencedRelation: "accessory_types"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "asset_accessories_asset_id_fkey"
            columns: ["organization_id", "asset_id"]
            isOneToOne: false
            referencedRelation: "assets"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "asset_accessories_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      assets: {
        Row: {
          accessories_note: string | null
          asset_tag: string
          assigned_employee_id: string | null
          category_id: number
          condition: string
          created_at: string
          created_by: string | null
          custom_values: NonNullable<Json>
          date_assigned: string | null
          department_id: number | null
          id: string
          invoice_no: string | null
          label_printed_at: string | null
          make: string | null
          model: string | null
          notes: string | null
          old_tag: string | null
          organization_id: number
          purchase_date: string | null
          purchase_price: number | null
          serial_number: string | null
          specification: string | null
          status: string
          supplier_id: number | null
          updated_at: string | null
          updated_by: string | null
          warranty_until: string | null
        }
        ComputedFields: never
        Insert: {
          accessories_note?: string | null
          asset_tag: string
          assigned_employee_id?: string | null
          category_id: number
          condition?: string
          created_at?: string
          created_by?: string | null
          custom_values?: NonNullable<Json>
          date_assigned?: string | null
          department_id?: number | null
          id?: string
          invoice_no?: string | null
          label_printed_at?: string | null
          make?: string | null
          model?: string | null
          notes?: string | null
          old_tag?: string | null
          organization_id?: number
          purchase_date?: string | null
          purchase_price?: number | null
          serial_number?: string | null
          specification?: string | null
          status?: string
          supplier_id?: number | null
          updated_at?: string | null
          updated_by?: string | null
          warranty_until?: string | null
        }
        Update: {
          accessories_note?: string | null
          asset_tag?: string
          assigned_employee_id?: string | null
          category_id?: number
          condition?: string
          created_at?: string
          created_by?: string | null
          custom_values?: NonNullable<Json>
          date_assigned?: string | null
          department_id?: number | null
          id?: string
          invoice_no?: string | null
          label_printed_at?: string | null
          make?: string | null
          model?: string | null
          notes?: string | null
          old_tag?: string | null
          organization_id?: number
          purchase_date?: string | null
          purchase_price?: number | null
          serial_number?: string | null
          specification?: string | null
          status?: string
          supplier_id?: number | null
          updated_at?: string | null
          updated_by?: string | null
          warranty_until?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "assets_assigned_employee_id_fkey"
            columns: ["organization_id", "assigned_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "assets_category_id_fkey"
            columns: ["organization_id", "category_id"]
            isOneToOne: false
            referencedRelation: "categories"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "assets_department_id_fkey"
            columns: ["organization_id", "department_id"]
            isOneToOne: false
            referencedRelation: "departments"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "assets_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "assets_supplier_id_fkey"
            columns: ["organization_id", "supplier_id"]
            isOneToOne: false
            referencedRelation: "vendors"
            referencedColumns: ["organization_id", "id"]
          },
        ]
      }
      audit_log: {
        Row: {
          action: string
          at: string
          id: number
          new_data: Json | null
          old_data: Json | null
          organization_id: number
          record_id: string
          table_name: string
          user_id: string | null
        }
        ComputedFields: never
        Insert: {
          action: string
          at?: string
          id?: never
          new_data?: Json | null
          old_data?: Json | null
          organization_id?: number
          record_id: string
          table_name: string
          user_id?: string | null
        }
        Update: {
          action?: string
          at?: string
          id?: never
          new_data?: Json | null
          old_data?: Json | null
          organization_id?: number
          record_id?: string
          table_name?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "audit_log_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      categories: {
        Row: {
          category_group: string
          custom_fields: NonNullable<Json>
          id: number
          is_active: boolean
          min_spares: number
          name: string
          next_tag_number: number
          organization_id: number
          service_interval_days: number | null
          tag_prefix: string
        }
        ComputedFields: never
        Insert: {
          category_group?: string
          custom_fields?: NonNullable<Json>
          id?: never
          is_active?: boolean
          min_spares?: number
          name: string
          next_tag_number?: number
          organization_id?: number
          service_interval_days?: number | null
          tag_prefix: string
        }
        Update: {
          category_group?: string
          custom_fields?: NonNullable<Json>
          id?: never
          is_active?: boolean
          min_spares?: number
          name?: string
          next_tag_number?: number
          organization_id?: number
          service_interval_days?: number | null
          tag_prefix?: string
        }
        Relationships: [
          {
            foreignKeyName: "categories_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      change_log: {
        Row: {
          accessories: string[]
          accessories_missing: string[]
          asset_id: string
          change_date: string
          change_no: string
          change_type: string
          condition: string | null
          created_at: string
          created_by: string | null
          from_employee_id: string | null
          from_text: string | null
          handover_form_id: number | null
          id: number
          organization_id: number
          reason: string | null
          to_employee_id: string | null
          to_text: string | null
        }
        ComputedFields: never
        Insert: {
          accessories?: string[]
          accessories_missing?: string[]
          asset_id: string
          change_date?: string
          change_no?: string
          change_type: string
          condition?: string | null
          created_at?: string
          created_by?: string | null
          from_employee_id?: string | null
          from_text?: string | null
          handover_form_id?: number | null
          id?: never
          organization_id?: number
          reason?: string | null
          to_employee_id?: string | null
          to_text?: string | null
        }
        Update: {
          accessories?: string[]
          accessories_missing?: string[]
          asset_id?: string
          change_date?: string
          change_no?: string
          change_type?: string
          condition?: string | null
          created_at?: string
          created_by?: string | null
          from_employee_id?: string | null
          from_text?: string | null
          handover_form_id?: number | null
          id?: never
          organization_id?: number
          reason?: string | null
          to_employee_id?: string | null
          to_text?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "change_log_asset_id_fkey"
            columns: ["organization_id", "asset_id"]
            isOneToOne: false
            referencedRelation: "assets"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "change_log_from_employee_id_fkey"
            columns: ["organization_id", "from_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "change_log_handover_form_id_fkey"
            columns: ["organization_id", "handover_form_id"]
            isOneToOne: false
            referencedRelation: "handover_forms"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "change_log_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "change_log_to_employee_id_fkey"
            columns: ["organization_id", "to_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["organization_id", "id"]
          },
        ]
      }
      departments: {
        Row: {
          id: number
          is_active: boolean
          name: string
          organization_id: number
        }
        ComputedFields: never
        Insert: {
          id?: never
          is_active?: boolean
          name: string
          organization_id?: number
        }
        Update: {
          id?: never
          is_active?: boolean
          name?: string
          organization_id?: number
        }
        Relationships: [
          {
            foreignKeyName: "departments_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      employees: {
        Row: {
          contact_no: string | null
          created_at: string
          created_by: string | null
          department_id: number | null
          designation: string | null
          full_name: string
          id: string
          joined_on: string | null
          left_on: string | null
          notes: string | null
          organization_id: number
          staff_id: string
          status: string
          updated_at: string | null
        }
        ComputedFields: never
        Insert: {
          contact_no?: string | null
          created_at?: string
          created_by?: string | null
          department_id?: number | null
          designation?: string | null
          full_name: string
          id?: string
          joined_on?: string | null
          left_on?: string | null
          notes?: string | null
          organization_id?: number
          staff_id: string
          status?: string
          updated_at?: string | null
        }
        Update: {
          contact_no?: string | null
          created_at?: string
          created_by?: string | null
          department_id?: number | null
          designation?: string | null
          full_name?: string
          id?: string
          joined_on?: string | null
          left_on?: string | null
          notes?: string | null
          organization_id?: number
          staff_id?: string
          status?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "employees_department_id_fkey"
            columns: ["organization_id", "department_id"]
            isOneToOne: false
            referencedRelation: "departments"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "employees_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      fault_log: {
        Row: {
          action_taken: string | null
          asset_id: string
          cost: number
          created_at: string
          created_by: string | null
          date_closed: string | null
          date_reported: string
          description: string
          fault_no: string
          holder_employee_id: string | null
          id: number
          organization_id: number
          remarks: string | null
          reported_by_employee_id: string | null
          reported_by_name: string | null
          service_line_id: number | null
          source: string
          status: string
          under_warranty: boolean
          updated_at: string | null
          vendor_id: number | null
        }
        ComputedFields: never
        Insert: {
          action_taken?: string | null
          asset_id: string
          cost?: number
          created_at?: string
          created_by?: string | null
          date_closed?: string | null
          date_reported?: string
          description: string
          fault_no?: string
          holder_employee_id?: string | null
          id?: never
          organization_id?: number
          remarks?: string | null
          reported_by_employee_id?: string | null
          reported_by_name?: string | null
          service_line_id?: number | null
          source?: string
          status?: string
          under_warranty?: boolean
          updated_at?: string | null
          vendor_id?: number | null
        }
        Update: {
          action_taken?: string | null
          asset_id?: string
          cost?: number
          created_at?: string
          created_by?: string | null
          date_closed?: string | null
          date_reported?: string
          description?: string
          fault_no?: string
          holder_employee_id?: string | null
          id?: never
          organization_id?: number
          remarks?: string | null
          reported_by_employee_id?: string | null
          reported_by_name?: string | null
          service_line_id?: number | null
          source?: string
          status?: string
          under_warranty?: boolean
          updated_at?: string | null
          vendor_id?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "fault_log_asset_id_fkey"
            columns: ["organization_id", "asset_id"]
            isOneToOne: false
            referencedRelation: "assets"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "fault_log_holder_employee_id_fkey"
            columns: ["organization_id", "holder_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "fault_log_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fault_log_reported_by_employee_id_fkey"
            columns: ["organization_id", "reported_by_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "fault_log_service_line_id_fkey"
            columns: ["organization_id", "service_line_id"]
            isOneToOne: false
            referencedRelation: "service_lines"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "fault_log_vendor_id_fkey"
            columns: ["organization_id", "vendor_id"]
            isOneToOne: false
            referencedRelation: "vendors"
            referencedColumns: ["organization_id", "id"]
          },
        ]
      }
      handover_forms: {
        Row: {
          created_at: string
          created_by: string | null
          data_backed_up: string | null
          employee_id: string
          form_date: string
          form_no: string
          from_employee_id: string | null
          id: number
          organization_id: number
          purpose: string
          remarks: string | null
          return_condition: string | null
          signed_copy_path: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          data_backed_up?: string | null
          employee_id: string
          form_date?: string
          form_no?: string
          from_employee_id?: string | null
          id?: never
          organization_id?: number
          purpose: string
          remarks?: string | null
          return_condition?: string | null
          signed_copy_path?: string | null
        }
        Update: {
          created_at?: string
          created_by?: string | null
          data_backed_up?: string | null
          employee_id?: string
          form_date?: string
          form_no?: string
          from_employee_id?: string | null
          id?: never
          organization_id?: number
          purpose?: string
          remarks?: string | null
          return_condition?: string | null
          signed_copy_path?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "handover_forms_employee_id_fkey"
            columns: ["organization_id", "employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "handover_forms_from_employee_id_fkey"
            columns: ["organization_id", "from_employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "handover_forms_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      import_mappings: {
        Row: {
          created_at: string
          created_by: string | null
          header_signature: string
          id: number
          mapping: NonNullable<Json>
          name: string
          organization_id: number
          updated_at: string | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          header_signature: string
          id?: never
          mapping: NonNullable<Json>
          name: string
          organization_id?: number
          updated_at?: string | null
        }
        Update: {
          created_at?: string
          created_by?: string | null
          header_signature?: string
          id?: never
          mapping?: NonNullable<Json>
          name?: string
          organization_id?: number
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "import_mappings_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      org_counters: {
        Row: {
          kind: string
          next_no: number
          organization_id: number
        }
        ComputedFields: never
        Insert: {
          kind: string
          next_no?: number
          organization_id: number
        }
        Update: {
          kind?: string
          next_no?: number
          organization_id?: number
        }
        Relationships: [
          {
            foreignKeyName: "org_counters_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      organizations: {
        Row: {
          clearance_acknowledgement: string[]
          clearance_title: string
          company_code: string
          created_at: string
          currency_code: string
          date_format: string
          department_word: string
          department_word_plural: string
          expires_at: string | null
          feature_faults: boolean
          feature_handover: boolean
          feature_photos: boolean
          feature_qr_reports: boolean
          feature_service: boolean
          feature_stock: boolean
          handover_acknowledgement: string[]
          handover_company_line: string | null
          handover_title: string
          id: number
          is_sandbox: boolean
          label_line: string
          labels: NonNullable<Json>
          logo_path: string | null
          main_colour: string
          name: string
          reminder_window_days: number
          report_rate_limit: number
          report_rate_limit_total: number
          report_thanks: string
          setup_completed_at: string | null
          short_name: string
          staff_id_type: string
          timezone: string
          updated_at: string | null
        }
        ComputedFields: never
        Insert: {
          clearance_acknowledgement?: string[]
          clearance_title?: string
          company_code: string
          created_at?: string
          currency_code?: string
          date_format?: string
          department_word?: string
          department_word_plural?: string
          expires_at?: string | null
          feature_faults?: boolean
          feature_handover?: boolean
          feature_photos?: boolean
          feature_qr_reports?: boolean
          feature_service?: boolean
          feature_stock?: boolean
          handover_acknowledgement?: string[]
          handover_company_line?: string | null
          handover_title?: string
          id?: never
          is_sandbox?: boolean
          label_line?: string
          labels?: NonNullable<Json>
          logo_path?: string | null
          main_colour?: string
          name: string
          reminder_window_days?: number
          report_rate_limit?: number
          report_rate_limit_total?: number
          report_thanks?: string
          setup_completed_at?: string | null
          short_name: string
          staff_id_type?: string
          timezone?: string
          updated_at?: string | null
        }
        Update: {
          clearance_acknowledgement?: string[]
          clearance_title?: string
          company_code?: string
          created_at?: string
          currency_code?: string
          date_format?: string
          department_word?: string
          department_word_plural?: string
          expires_at?: string | null
          feature_faults?: boolean
          feature_handover?: boolean
          feature_photos?: boolean
          feature_qr_reports?: boolean
          feature_service?: boolean
          feature_stock?: boolean
          handover_acknowledgement?: string[]
          handover_company_line?: string | null
          handover_title?: string
          id?: never
          is_sandbox?: boolean
          label_line?: string
          labels?: NonNullable<Json>
          logo_path?: string | null
          main_colour?: string
          name?: string
          reminder_window_days?: number
          report_rate_limit?: number
          report_rate_limit_total?: number
          report_thanks?: string
          setup_completed_at?: string | null
          short_name?: string
          staff_id_type?: string
          timezone?: string
          updated_at?: string | null
        }
        Relationships: []
      }
      photos: {
        Row: {
          created_at: string
          created_by: string | null
          entity_id: string
          entity_type: string
          id: number
          kind: string
          organization_id: number
          storage_path: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          entity_id: string
          entity_type: string
          id?: never
          kind: string
          organization_id?: number
          storage_path: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          entity_id?: string
          entity_type?: string
          id?: never
          kind?: string
          organization_id?: number
          storage_path?: string
        }
        Relationships: [
          {
            foreignKeyName: "photos_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      profiles: {
        Row: {
          created_at: string
          employee_id: string | null
          full_name: string
          id: string
          organization_id: number
          role: string
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          employee_id?: string | null
          full_name: string
          id: string
          organization_id?: number
          role: string
        }
        Update: {
          created_at?: string
          employee_id?: string | null
          full_name?: string
          id?: string
          organization_id?: number
          role?: string
        }
        Relationships: [
          {
            foreignKeyName: "profiles_employee_id_fkey"
            columns: ["organization_id", "employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "profiles_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      service_jobs: {
        Row: {
          created_at: string
          created_by: string | null
          id: number
          invoice_no: string | null
          invoice_total: number | null
          job_no: string
          job_type: string
          notes: string | null
          organization_id: number
          service_date: string
          vendor_id: number | null
        }
        ComputedFields: never
        Insert: {
          created_at?: string
          created_by?: string | null
          id?: never
          invoice_no?: string | null
          invoice_total?: number | null
          job_no?: string
          job_type: string
          notes?: string | null
          organization_id?: number
          service_date?: string
          vendor_id?: number | null
        }
        Update: {
          created_at?: string
          created_by?: string | null
          id?: never
          invoice_no?: string | null
          invoice_total?: number | null
          job_no?: string
          job_type?: string
          notes?: string | null
          organization_id?: number
          service_date?: string
          vendor_id?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "service_jobs_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "service_jobs_vendor_id_fkey"
            columns: ["organization_id", "vendor_id"]
            isOneToOne: false
            referencedRelation: "vendors"
            referencedColumns: ["organization_id", "id"]
          },
        ]
      }
      service_lines: {
        Row: {
          asset_id: string
          cost: number
          id: number
          job_id: number
          next_due_date: string | null
          notes: string | null
          organization_id: number
          work_done: string
        }
        ComputedFields: never
        Insert: {
          asset_id: string
          cost?: number
          id?: never
          job_id: number
          next_due_date?: string | null
          notes?: string | null
          organization_id?: number
          work_done: string
        }
        Update: {
          asset_id?: string
          cost?: number
          id?: never
          job_id?: number
          next_due_date?: string | null
          notes?: string | null
          organization_id?: number
          work_done?: string
        }
        Relationships: [
          {
            foreignKeyName: "service_lines_asset_id_fkey"
            columns: ["organization_id", "asset_id"]
            isOneToOne: false
            referencedRelation: "assets"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "service_lines_job_id_fkey"
            columns: ["organization_id", "job_id"]
            isOneToOne: false
            referencedRelation: "service_jobs"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "service_lines_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      stock_items: {
        Row: {
          id: number
          is_active: boolean
          item_code: string
          name: string
          notes: string | null
          organization_id: number
          qty_on_hand: number
          reorder_level: number
          unit: string
        }
        ComputedFields: never
        Insert: {
          id?: never
          is_active?: boolean
          item_code?: string
          name: string
          notes?: string | null
          organization_id?: number
          qty_on_hand?: number
          reorder_level?: number
          unit?: string
        }
        Update: {
          id?: never
          is_active?: boolean
          item_code?: string
          name?: string
          notes?: string | null
          organization_id?: number
          qty_on_hand?: number
          reorder_level?: number
          unit?: string
        }
        Relationships: [
          {
            foreignKeyName: "stock_items_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
      stock_movements: {
        Row: {
          change_log_id: number | null
          created_at: string
          created_by: string | null
          department_id: number | null
          employee_id: string | null
          id: number
          movement_date: string
          movement_type: string
          notes: string | null
          organization_id: number
          qty_change: number
          reference: string | null
          stock_item_id: number
          unit_cost: number | null
          vendor_id: number | null
        }
        ComputedFields: never
        Insert: {
          change_log_id?: number | null
          created_at?: string
          created_by?: string | null
          department_id?: number | null
          employee_id?: string | null
          id?: never
          movement_date?: string
          movement_type: string
          notes?: string | null
          organization_id?: number
          qty_change: number
          reference?: string | null
          stock_item_id: number
          unit_cost?: number | null
          vendor_id?: number | null
        }
        Update: {
          change_log_id?: number | null
          created_at?: string
          created_by?: string | null
          department_id?: number | null
          employee_id?: string | null
          id?: never
          movement_date?: string
          movement_type?: string
          notes?: string | null
          organization_id?: number
          qty_change?: number
          reference?: string | null
          stock_item_id?: number
          unit_cost?: number | null
          vendor_id?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "stock_movements_change_log_id_fkey"
            columns: ["organization_id", "change_log_id"]
            isOneToOne: false
            referencedRelation: "change_log"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "stock_movements_department_id_fkey"
            columns: ["organization_id", "department_id"]
            isOneToOne: false
            referencedRelation: "departments"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "stock_movements_employee_id_fkey"
            columns: ["organization_id", "employee_id"]
            isOneToOne: false
            referencedRelation: "employees"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "stock_movements_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "stock_movements_stock_item_id_fkey"
            columns: ["organization_id", "stock_item_id"]
            isOneToOne: false
            referencedRelation: "stock_items"
            referencedColumns: ["organization_id", "id"]
          },
          {
            foreignKeyName: "stock_movements_vendor_id_fkey"
            columns: ["organization_id", "vendor_id"]
            isOneToOne: false
            referencedRelation: "vendors"
            referencedColumns: ["organization_id", "id"]
          },
        ]
      }
      vendors: {
        Row: {
          contact_person: string | null
          created_at: string
          email: string | null
          id: number
          is_active: boolean
          kind: string
          name: string
          notes: string | null
          organization_id: number
          phone: string | null
        }
        ComputedFields: never
        Insert: {
          contact_person?: string | null
          created_at?: string
          email?: string | null
          id?: never
          is_active?: boolean
          kind?: string
          name: string
          notes?: string | null
          organization_id?: number
          phone?: string | null
        }
        Update: {
          contact_person?: string | null
          created_at?: string
          email?: string | null
          id?: never
          is_active?: boolean
          kind?: string
          name?: string
          notes?: string | null
          organization_id?: number
          phone?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "vendors_organization_id_fkey"
            columns: ["organization_id"]
            isOneToOne: false
            referencedRelation: "organizations"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Views: {
      v_category_summary: {
        Row: {
          active_total: number | null
          below_min: boolean | null
          category: string | null
          category_group: string | null
          category_id: number | null
          faulty: number | null
          in_use: number | null
          lost_stolen: number | null
          min_spares: number | null
          spare: number | null
          tag_prefix: string | null
          under_repair: number | null
        }
        ComputedFields: never
        Relationships: []
      }
      v_dashboard: {
        Row: {
          active_total: number | null
          categories_below_min: number | null
          due_soon: number | null
          faulty_or_repair: number | null
          in_use: number | null
          in_use_without_holder: number | null
          lost_stolen: number | null
          open_faults: number | null
          open_qr_faults: number | null
          overdue: number | null
          spare_total: number | null
          stock_to_reorder: number | null
        }
        ComputedFields: never
        Relationships: []
      }
      v_department_summary: {
        Row: {
          active_total: number | null
          category: string | null
          category_id: number | null
          department: string | null
          department_id: number | null
        }
        ComputedFields: never
        Relationships: []
      }
      v_due_soon: {
        Row: {
          asset_id: string | null
          asset_tag: string | null
          category: string | null
          days_left: number | null
          detail: string | null
          due_date: string | null
          kind: string | null
          make: string | null
          model: string | null
          overdue: boolean | null
        }
        ComputedFields: never
        Relationships: []
      }
      v_employee_holdings: {
        Row: {
          accessories: string[] | null
          asset_id: string | null
          asset_tag: string | null
          category: string | null
          condition: string | null
          date_assigned: string | null
          employee_id: string | null
          employee_status: string | null
          full_name: string | null
          make: string | null
          model: string | null
          serial_number: string | null
        }
        ComputedFields: never
        Relationships: []
      }
      v_open_faults: {
        Row: {
          age_days: number | null
          asset_tag: string | null
          category: string | null
          date_reported: string | null
          description: string | null
          fault_id: number | null
          fault_no: string | null
          holder: string | null
          make: string | null
          model: string | null
          source: string | null
          status: string | null
          vendor: string | null
        }
        ComputedFields: never
        Relationships: []
      }
      v_stock_levels: {
        Row: {
          is_active: boolean | null
          item_code: string | null
          name: string | null
          needs_reorder: boolean | null
          qty_on_hand: number | null
          reorder_level: number | null
          stock_item_id: number | null
          unit: string | null
        }
        ComputedFields: never
        Insert: {
          is_active?: boolean | null
          item_code?: string | null
          name?: string | null
          needs_reorder?: never
          qty_on_hand?: number | null
          reorder_level?: number | null
          stock_item_id?: number | null
          unit?: string | null
        }
        Update: {
          is_active?: boolean | null
          item_code?: string | null
          name?: string | null
          needs_reorder?: never
          qty_on_hand?: number | null
          reorder_level?: number | null
          stock_item_id?: number | null
          unit?: string | null
        }
        Relationships: []
      }
    }
    Functions: {
      _accessory_names: { Args: { p_ids: number[] }; Returns: string[] }
      _accessory_stock_back: {
        Args: {
          p_accessory_type_id: number
          p_change_log_id: number
          p_date: string
          p_employee_id: string
          p_reference: string
        }
        Returns: undefined
      }
      _accessory_stock_out: {
        Args: {
          p_accessory_type_id: number
          p_change_log_id: number
          p_date: string
          p_department_id: number
          p_employee_id: string
          p_reference: string
        }
        Returns: undefined
      }
      _allow_asset_moves: { Args: Record<PropertyKey, never>; Returns: string }
      _apply_template: { Args: { p_key: string; p_org: number }; Returns: Json }
      _check_labels: { Args: { p: Json }; Returns: undefined }
      _clean_tag: { Args: { p_tag: string }; Returns: string }
      _default_labels: { Args: Record<PropertyKey, never>; Returns: Json }
      _default_org_id: { Args: Record<PropertyKey, never>; Returns: number }
      _department_name: { Args: { p_id: number }; Returns: string }
      _end_of_life: {
        Args: {
          p_asset_id: string
          p_date: string
          p_reason: string
          p_to: string
        }
        Returns: undefined
      }
      _feature_on: {
        Args: { p_feature: string; p_org: number }
        Returns: boolean
      }
      _in_sandbox: { Args: Record<PropertyKey, never>; Returns: boolean }
      _int_array: { Args: { p: Json }; Returns: number[] }
      _load_example_data: {
        Args: Record<PropertyKey, never>
        Returns: undefined
      }
      _only_org_id: { Args: Record<PropertyKey, never>; Returns: number }
      _org_today: { Args: { p_at?: string; p_org: number }; Returns: string }
      _qr_hourly_ceiling: { Args: Record<PropertyKey, never>; Returns: number }
      _require_admin: { Args: Record<PropertyKey, never>; Returns: undefined }
      _restore_asset_moves: { Args: { p_previous: string }; Returns: undefined }
      _status_label: { Args: { p_status: string }; Returns: string }
      _template: { Args: { p_key: string }; Returns: Json }
      add_assets: {
        Args: {
          p_category_id: number
          p_fields?: Json
          p_qty: number
          p_serials?: string[]
        }
        Returns: string[]
      }
      apply_template: { Args: { p_key: string }; Returns: Json }
      back_from_repair: {
        Args: {
          p_asset_id: string
          p_condition: string
          p_date?: string
          p_next_status?: string
          p_reason?: string
        }
        Returns: undefined
      }
      change_asset_department: {
        Args: {
          p_asset_id: string
          p_date?: string
          p_department_id: number
          p_reason?: string
        }
        Returns: undefined
      }
      change_asset_status: {
        Args: {
          p_asset_id: string
          p_date?: string
          p_reason: string
          p_status: string
        }
        Returns: undefined
      }
      company_code_locked: {
        Args: Record<PropertyKey, never>
        Returns: boolean
      }
      create_organization: {
        Args: {
          p_company_code: string
          p_name: string
          p_short_name: string
          p_template?: string
        }
        Returns: number
      }
      current_org_id: { Args: Record<PropertyKey, never>; Returns: number }
      dispose_asset: {
        Args: { p_asset_id: string; p_date?: string; p_reason: string }
        Returns: undefined
      }
      get_branding: {
        Args: Record<PropertyKey, never>
        Returns: {
          logo_path: string
          main_colour: string
          name: string
          short_name: string
        }[]
      }
      get_public_asset: {
        Args: { p_tag: string }
        Returns: {
          asset_tag: string
          category: string
          company_name: string
          company_short_name: string
          logo_path: string
          main_colour: string
          make: string
          model: string
          photos: boolean
          qr_reports: boolean
          report_thanks: string
        }[]
      }
      import_workbook: { Args: { p_payload: Json }; Returns: Json }
      is_admin: { Args: Record<PropertyKey, never>; Returns: boolean }
      is_viewer_or_admin: { Args: Record<PropertyKey, never>; Returns: boolean }
      issue_assets: {
        Args: {
          p_employee_id: string
          p_issue_date?: string
          p_items: Json
          p_make_form?: boolean
          p_reason?: string
        }
        Returns: string
      }
      next_asset_tag: { Args: { p_category_id: number }; Returns: string }
      normalise_staff_id: {
        Args: { p_type: string; p_value: string }
        Returns: string
      }
      org_timezone: { Args: Record<PropertyKey, never>; Returns: string }
      org_today: { Args: { p_at?: string }; Returns: string }
      ping: { Args: Record<PropertyKey, never>; Returns: number }
      purge_demo_sandboxes: {
        Args: Record<PropertyKey, never>
        Returns: number
      }
      record_service_job: {
        Args: { p_header: Json; p_lines: Json }
        Returns: string
      }
      retire_asset: {
        Args: { p_asset_id: string; p_date?: string; p_reason: string }
        Returns: undefined
      }
      return_assets: {
        Args: {
          p_data_backed_up?: string
          p_items: Json
          p_make_form?: boolean
          p_remarks?: string
          p_return_condition?: string
          p_return_date?: string
        }
        Returns: string
      }
      send_for_repair: {
        Args: {
          p_asset_id: string
          p_date?: string
          p_fault_id?: number
          p_reason?: string
          p_vendor_id?: number
        }
        Returns: undefined
      }
      set_asset_accessories: {
        Args: { p_accessory_type_ids: number[]; p_asset_id: string }
        Returns: undefined
      }
      set_demo_role: { Args: { p_role: string }; Returns: undefined }
      staff_id_rule: { Args: { p_type: string }; Returns: string }
      start_demo: { Args: { p_kind: string }; Returns: number }
      submit_fault_report: {
        Args: {
          p_description: string
          p_photo_path?: string
          p_reporter_name: string
          p_tag: string
        }
        Returns: string
      }
      transfer_assets: {
        Args: {
          p_asset_ids: string[]
          p_from_employee_id: string
          p_make_form?: boolean
          p_reason?: string
          p_to_employee_id: string
          p_transfer_date?: string
        }
        Returns: string
      }
    }
    Enums: {
      [_ in never]: never
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    keyof DefaultSchema["Tables"] | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    keyof DefaultSchema["Tables"] | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    keyof DefaultSchema["Enums"] | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  graphql_public: {
    Enums: {},
  },
  public: {
    Enums: {},
  },
} as const
