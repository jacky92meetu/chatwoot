# == Schema Information
#
# Table name: ai_tools_tenant_routes(Per-account routing to credential-isolated AiTools subworkflows)
#
#  agent_api_token          :text             not null
#  bot_api_token            :text             not null
#  chatwoot_base_url        :text             default("http://chatwoot:3000"), not null
#  is_active                :boolean          default(TRUE), not null
#  created_at               :timestamptz      not null
#  updated_at               :timestamptz      not null
#  account_id               :bigint           not null, primary key
#  chatwoot_api_workflow_id :string(36)       not null
#
# Foreign Keys
#
#  ai_tools_tenant_routes_account_id_fkey  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsTenantRoute < ApplicationRecord
  self.table_name = 'ai_tools_tenant_routes'
  self.primary_key = 'account_id'

  belongs_to :account
end
