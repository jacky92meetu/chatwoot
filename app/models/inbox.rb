# frozen_string_literal: true

# == Schema Information
#
# Table name: inboxes
#
#  id                            :integer          not null, primary key
#  ai_reply_settings             :jsonb            not null
#  allow_messages_after_resolved :boolean          default(TRUE)
#  auto_assignment_config        :jsonb
#  business_name                 :string
#  channel_type                  :string
#  csat_config                   :jsonb            not null
#  csat_survey_enabled           :boolean          default(FALSE)
#  email_address                 :string
#  enable_auto_assignment        :boolean          default(TRUE)
#  enable_email_collect          :boolean          default(TRUE)
#  greeting_enabled              :boolean          default(FALSE)
#  greeting_message              :string
#  lock_to_single_conversation   :boolean          default(FALSE), not null
#  name                          :string           not null
#  out_of_office_message         :string
#  sender_name_type              :integer          default("friendly"), not null
#  timezone                      :string           default("UTC")
#  working_hours_enabled         :boolean          default(FALSE)
#  created_at                    :datetime         not null
#  updated_at                    :datetime         not null
#  account_id                    :integer          not null
#  channel_id                    :integer          not null
#  portal_id                     :bigint
#
# Indexes
#
#  index_inboxes_on_account_id                   (account_id)
#  index_inboxes_on_channel_id_and_channel_type  (channel_id,channel_type)
#  index_inboxes_on_portal_id                    (portal_id)
#
# Foreign Keys
#
#  fk_rails_...  (portal_id => portals.id)
#

class Inbox < ApplicationRecord
  include Reportable
  include Avatarable
  include OutOfOffisable
  include AccountCacheRevalidator
  include InboxAgentAvailability
  include InboxBrandedEmailLayoutable
  include InboxBotStatus

  # Not allowing characters:
  validates :name, presence: true
  validates :account_id, presence: true
  validates :timezone, inclusion: { in: TZInfo::Timezone.all_identifiers }
  validates :out_of_office_message, length: { maximum: Limits::OUT_OF_OFFICE_MESSAGE_MAX_LENGTH }
  validates :greeting_message, length: { maximum: Limits::GREETING_MESSAGE_MAX_LENGTH }
  validate :ensure_valid_max_assignment_limit

  belongs_to :account
  belongs_to :portal, optional: true

  belongs_to :channel, polymorphic: true, dependent: :destroy

  has_many :campaigns, dependent: :destroy_async
  has_many :contact_inboxes, dependent: :destroy_async
  has_many :contacts, through: :contact_inboxes

  has_many :inbox_members, dependent: :destroy_async
  has_many :members, through: :inbox_members, source: :user
  has_many :conversations, dependent: :destroy_async
  has_many :messages, dependent: :destroy_async
  has_many :email_templates, dependent: :destroy_async

  has_one :inbox_assignment_policy, dependent: :destroy
  has_one :assignment_policy, through: :inbox_assignment_policy
  has_one :agent_bot_inbox, dependent: :destroy_async
  has_one :agent_bot, through: :agent_bot_inbox
  has_many :webhooks, dependent: :destroy_async
  has_many :hooks, dependent: :destroy_async, class_name: 'Integrations::Hook'

  enum sender_name_type: { friendly: 0, professional: 1 }

  before_destroy :capture_filtered_unread_count_user_ids, prepend: true
  after_destroy :delete_round_robin_agents

  after_create_commit :dispatch_create_event
  after_create_commit :provision_ai_tools_bot
  after_update_commit :dispatch_update_event
  after_update_commit :sync_whatsapp_connection, if: :saved_change_to_name?
  after_destroy_commit :invalidate_filtered_unread_counts_after_destroy
  after_destroy_commit :cleanup_whatsapp_connection

  scope :order_by_name, -> { order('lower(name) ASC') }

  # Adds multiple members to the inbox
  # @param user_ids [Array<Integer>] Array of user IDs to add as members
  # @return [void]
  def add_members(user_ids)
    inbox_members.create!(user_ids.map { |user_id| { user_id: user_id } })
    update_account_cache
  end

  # Removes multiple members from the inbox
  # @param user_ids [Array<Integer>] Array of user IDs to remove
  # @return [void]
  def remove_members(user_ids)
    inbox_members.where(user_id: user_ids).destroy_all
    update_account_cache
  end

  # Sanitizes inbox name for balanced email provider compatibility
  # ALLOWS: /'._- and Unicode letters/numbers/emojis
  # REMOVES: Forbidden chars (\<>@"()) + spam-trigger symbols (!#$%&*+=?^`{|}~)
  def sanitized_name
    return default_name_for_blank_name if name.blank?

    sanitized = apply_sanitization_rules(name)
    sanitized.blank? && email? ? display_name_from_email : sanitized
  end

  def sanitized_business_name
    sanitize_raw_name(business_name) || sanitized_name
  end

  def sms?
    channel_type == 'Channel::Sms'
  end

  def facebook?
    channel_type == 'Channel::FacebookPage'
  end

  def instagram?
    (facebook? || instagram_direct?) && channel.instagram_id.present?
  end

  def instagram_direct?
    channel_type == 'Channel::Instagram'
  end

  def tiktok?
    channel_type == 'Channel::Tiktok'
  end

  def web_widget?
    channel_type == 'Channel::WebWidget'
  end

  def api?
    channel_type == 'Channel::Api'
  end

  def ai_reply_settings_hash
    (ai_reply_settings || {}).with_indifferent_access
  end

  def ai_reply_in_direct?
    value = ai_reply_settings_hash['reply_in_direct']
    value.nil? || ActiveModel::Type::Boolean.new.cast(value)
  end

  def ai_reply_in_groups?
    ActiveModel::Type::Boolean.new.cast(ai_reply_settings_hash['reply_in_groups']) == true
  end

  def ai_reply_group_allowed?(chat_id)
    return false unless ai_reply_in_groups?

    Array(ai_reply_settings_hash['group_ids']).map(&:to_s).include?(chat_id.to_s)
  end

  def whatsapp_inbound_mode
    mode = ai_reply_settings_hash['inbound_mode'].to_s
    %w[all selected].include?(mode) ? mode : 'all'
  end

  def whatsapp_inbound_selected?
    whatsapp_inbound_mode == 'selected'
  end

  def whatsapp_inbound_chat_ids
    Array(ai_reply_settings_hash['inbound_chat_ids']).flat_map { |id| id.to_s.split(/[\n,]/) }
                                                    .map(&:strip).compact_blank
  end

  # True when this inbox is not filtering, or the WhatsApp JID/phone is on the allowlist.
  def whatsapp_inbound_allowed?(source_id)
    return true unless personal_whatsapp?
    return true unless whatsapp_inbound_selected?

    raw = source_id.to_s.strip
    return false if raw.blank?

    ids = whatsapp_inbound_chat_ids
    return true if ids.include?(raw)

    normalized = Whatsapp::ChatId.normalize(raw)
    ids.any? { |id| Whatsapp::ChatId.normalize(id) == normalized }
  end

  def ai_reply_keyword_match?(content)
    keyword = ai_reply_settings_hash['keyword'].to_s.strip.delete_prefix('@')
    return true if keyword.blank?

    content.to_s.scan(/[A-Za-z0-9_@]+/).any? do |token|
      token.delete_prefix('@').casecmp?(keyword)
    end
  end

  def ai_reply_quote?
    ActiveModel::Type::Boolean.new.cast(ai_reply_settings_hash['reply_to_customer']) == true
  end

  def ai_reply_to_self?
    ActiveModel::Type::Boolean.new.cast(ai_reply_settings_hash['reply_to_self']) == true
  end

  def ai_reply_followup_after_keyword?
    ActiveModel::Type::Boolean.new.cast(ai_reply_settings_hash['followup_after_keyword']) == true
  end

  def personal_whatsapp?
    return false unless api?

    managed_whatsapp? || WhatsappConnection.exists?(inbox_id: id)
  end

  def managed_whatsapp?
    return false unless api?

    attributes = channel&.additional_attributes
    attributes.present? && attributes.to_h['managed_whatsapp'] == true
  end

  def personal_whatsapp_phone_number
    return unless personal_whatsapp?

    WhatsappConnection.find_by(inbox_id: id)&.phone_number&.presence
  end

  # Agent-safe health state. Never expose connection IDs, QR payloads, or
  # provider errors here; this is consumed by the dashboard inbox list and
  # conversation banner.
  def whatsapp_health
    return unless personal_whatsapp?

    connection = WhatsappConnection.find_by(inbox_id: id)
    state = WhatsappConnection.health_state(connection&.status)

    {
      state: state,
      needs_attention: state != 'connected',
      last_checked_at: connection&.updated_at
    }
  end

  def email?
    channel_type == 'Channel::Email'
  end

  def twilio?
    channel_type == 'Channel::TwilioSms'
  end

  def twitter?
    channel_type == 'Channel::TwitterProfile'
  end

  def telegram?
    channel_type == 'Channel::Telegram'
  end

  def whatsapp?
    channel_type == 'Channel::Whatsapp'
  end

  def twilio_whatsapp?
    channel_type == 'Channel::TwilioSms' && channel.medium == 'whatsapp'
  end

  def assignable_agents
    (account.users.where(id: members.select(:user_id)) + account.administrators).uniq
  end

  def inbox_type
    channel.name
  end

  def webhook_data
    {
      id: id,
      name: name
    }
  end

  def callback_webhook_url
    case channel_type
    when 'Channel::TwilioSms'
      "#{ENV.fetch('FRONTEND_URL', nil)}/twilio/callback"
    when 'Channel::Sms'
      "#{ENV.fetch('FRONTEND_URL', nil)}/webhooks/sms/#{channel.phone_number.delete_prefix('+')}"
    when 'Channel::Line'
      "#{ENV.fetch('FRONTEND_URL', nil)}/webhooks/line/#{channel.line_channel_id}"
    when 'Channel::Whatsapp'
      "#{ENV.fetch('FRONTEND_URL', nil)}/webhooks/whatsapp/#{channel.phone_number}"
    end
  end

  def member_ids_with_assignment_capacity
    members.ids
  end

  def auto_assignment_v2_enabled?
    account.feature_enabled?('assignment_v2')
  end

  # Callers (Reauthorizable) only invoke this on a real transition, so the previous
  # value is always the inverse of the new boolean value.
  def dispatch_reauthorization_event(reauthorization_required)
    return if ENV['ENABLE_INBOX_EVENTS'].blank?

    changed_attributes = { reauthorization_required: [!reauthorization_required, reauthorization_required] }
    Rails.configuration.dispatcher.dispatch(INBOX_UPDATED, Time.zone.now, inbox: self, changed_attributes: changed_attributes)
  end

  private

  def default_name_for_blank_name
    email? ? display_name_from_email : ''
  end

  def sanitize_raw_name(raw)
    return nil if raw.blank?

    result = apply_sanitization_rules(raw)
    result.presence
  end

  def apply_sanitization_rules(name)
    name.gsub(/[\\<>@"!#$%&*+=?^`{|}~:;()]/, '')        # Remove forbidden chars
        .gsub(/[\x00-\x1F\x7F]/, ' ')                   # Replace control chars with spaces
        .gsub(/\A[[:punct:]]+|[[:punct:]]+\z/, '')      # Remove leading/trailing punctuation
        .gsub(/\s+/, ' ')                               # Normalize spaces
        .strip
  end

  def display_name_from_email
    channel.email.split('@').first.parameterize.titleize
  end

  def provision_ai_tools_bot
    AiTools::ProvisionAccountJob.perform_later(account, self)
  end

  def sync_whatsapp_connection
    return unless channel_type == 'Channel::Api'
    return unless Whatsapp::EvolutionClient.configured?

    Whatsapp::SyncInboxJob.perform_later(self)
  end

  def cleanup_whatsapp_connection
    return unless channel_type == 'Channel::Api'
    return unless Whatsapp::EvolutionClient.configured?

    Whatsapp::CleanupInboxJob.perform_later(id)
  end

  def dispatch_create_event
    return if ENV['ENABLE_INBOX_EVENTS'].blank?

    Rails.configuration.dispatcher.dispatch(INBOX_CREATED, Time.zone.now, inbox: self)
  end

  def dispatch_update_event
    return if ENV['ENABLE_INBOX_EVENTS'].blank?

    Rails.configuration.dispatcher.dispatch(INBOX_UPDATED, Time.zone.now, inbox: self, changed_attributes: previous_changes)
  end

  def ensure_valid_max_assignment_limit
    # overridden in enterprise/app/models/enterprise/inbox.rb
  end

  def delete_round_robin_agents
    ::AutoAssignment::InboxRoundRobinService.new(inbox: self).clear_queue
  end

  def capture_filtered_unread_count_user_ids
    return if account.blank?

    @filtered_unread_count_user_ids = (inbox_members.pluck(:user_id) + account.account_users.administrator.pluck(:user_id)).uniq
  end

  def invalidate_filtered_unread_counts_after_destroy
    invalidator = ::Conversations::UnreadCounts::FilteredCountInvalidator.new(account)
    invalidator.conversation_changed!
    invalidator.users_visibility_changed!(user_ids: @filtered_unread_count_user_ids)
  end

  def check_channel_type?
    ['Channel::Email', 'Channel::Api', 'Channel::WebWidget'].include?(channel_type)
  end
end

Inbox.prepend_mod_with('Inbox')
Inbox.include_mod_with('Audit::Inbox')
Inbox.include_mod_with('Concerns::Inbox')
