# Creates an API inbox for a new WhatsApp number by cloning the settings of
# the template inbox (default: the first API inbox of WHATSAPP_TEMPLATE_ACCOUNT_ID).
class Whatsapp::InboxProvisioner
  CLONED_ATTRIBUTES = %i[
    enable_auto_assignment
    greeting_enabled
    greeting_message
    working_hours_enabled
    out_of_office_message
    timezone
    enable_email_collect
    csat_survey_enabled
    allow_messages_after_resolved
    auto_assignment_config
    lock_to_single_conversation
    sender_name_type
    business_name
    csat_config
  ].freeze

  def initialize(account:, label:, instance_name:)
    @account = account
    @label = label.presence || 'WhatsApp'
    @instance_name = instance_name
  end

  def perform
    template = template_inbox

    inbox = Inbox.new(
      account: @account,
      name: unique_name(template),
      channel: build_channel(template),
      **cloned_attributes(template)
    )
    inbox.save!
    clone_agent_bot(template, inbox) if template
    inbox
  end

  def self.webhook_url_for(instance_name)
    base = ENV.fetch('WHATSAPP_EVOLUTION_WEBHOOK_BASE', 'http://evolution-api:8080').chomp('/')
    "#{base}/chatwoot/webhook/#{ERB::Util.url_encode(instance_name)}"
  end

  private

  def template_account
    @template_account ||= Account.find_by(id: ENV.fetch('WHATSAPP_TEMPLATE_ACCOUNT_ID', 1))
  end

  def template_inbox
    return @template_inbox if defined?(@template_inbox)

    @template_inbox = if ENV['WHATSAPP_TEMPLATE_INBOX_ID'].present?
                        template_account&.inboxes&.find_by(id: ENV['WHATSAPP_TEMPLATE_INBOX_ID'])
                      else
                        template_account&.inboxes&.where(channel_type: 'Channel::Api')&.order(:id)&.first
                      end
  end

  def build_channel(template)
    source = template&.channel
    Channel::Api.new(
      account_id: @account.id,
      webhook_url: webhook_url,
      hmac_mandatory: source&.hmac_mandatory || false,
      additional_attributes: (source&.additional_attributes || {}).merge(
        'managed_whatsapp' => true
      )
    )
  end

  def webhook_url
    self.class.webhook_url_for(@instance_name)
  end

  def unique_name(template)
    base = template ? "#{template.name} - #{@label}".strip : @label
    candidate = base
    suffix = 2
    while @account.inboxes.exists?(name: candidate)
      candidate = "#{base} #{suffix}"
      suffix += 1
    end
    candidate
  end

  def cloned_attributes(template)
    return {} unless template

    CLONED_ATTRIBUTES.index_with { |attribute| template.public_send(attribute) }
  end

  def clone_agent_bot(template, inbox)
    bot = template.agent_bot_inbox&.agent_bot
    AgentBotInbox.create!(inbox: inbox, agent_bot: bot, account_id: @account.id) if bot
  end
end
