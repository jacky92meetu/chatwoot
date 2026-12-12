class Api::V1::Accounts::Whatsapp::EvolutionConnectionsController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?
  before_action :fetch_connection, only: [:show, :reconnect, :disconnect, :destroy]
  before_action :fetch_inbox, only: [:show_for_inbox, :reconnect_for_inbox, :groups_for_inbox, :audience_for_inbox]
  before_action :authorize_inbox, only: [:show, :reconnect, :disconnect, :destroy]

  def create
    authorize ::Inbox, :create?

    inbox, data = Whatsapp::TenantSync.new(Current.account).create_connection(
      label: params[:label],
      phone_number: params[:phone_number]
    )

    render json: public_payload(data.merge('inbox' => { 'id' => inbox.id, 'name' => inbox.name })), status: :created
  rescue Whatsapp::NumberRegistry::DuplicateNumberError => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp Local Connection] create failed: #{e.class}: #{e.message}")
    render json: { error: 'Could not create the WhatsApp connection. Please try again.' }, status: :unprocessable_entity
  end

  def show_for_inbox
    connection = WhatsappConnection.find_by(account_id: Current.account.id, inbox_id: @inbox.id)
    if connection
      return render json: public_payload(Whatsapp::TenantSync.new(Current.account).connection(connection.id))
    end
    return head :not_found unless @inbox.personal_whatsapp?

    render json: disconnected_payload(@inbox)
  rescue Whatsapp::NumberRegistry::DuplicateNumberError => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp Local Connection] inbox show failed: #{e.class}: #{e.message}")
    render json: { error: 'Could not load the WhatsApp connection status. Please try again.' }, status: :unprocessable_entity
  end

  def reconnect_for_inbox
    return head :not_found unless @inbox.personal_whatsapp?

    authorize @inbox, :update?
    render json: public_payload(Whatsapp::TenantSync.new(Current.account).reconnect_inbox(@inbox))
  rescue Whatsapp::NumberRegistry::DuplicateNumberError => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp Local Connection] inbox reconnect failed: #{e.class}: #{e.message}")
    render json: { error: 'Could not reconnect the WhatsApp session. Please try again.' }, status: :unprocessable_entity
  end

  def groups_for_inbox
    return head :not_found unless @inbox.personal_whatsapp?

    record = WhatsappConnection.find_by(account_id: Current.account.id, inbox_id: @inbox.id)
    return head :not_found unless record

    groups = Whatsapp::EvolutionClient.new.fetch_all_groups(record.external_id, get_participants: false)
    render json: { groups: Array(groups).map { |group| group_payload(group) } }
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp Local Connection] groups failed: #{e.class}: #{e.message}")
    render json: { error: 'Could not load WhatsApp groups. Please try again.' }, status: :unprocessable_entity
  end

  # Direct customers and groups available for the inbound allowlist picker.
  def audience_for_inbox
    return head :not_found unless @inbox.personal_whatsapp?

    record = WhatsappConnection.find_by(account_id: Current.account.id, inbox_id: @inbox.id)
    return head :not_found unless record

    client = Whatsapp::EvolutionClient.new
    contacts = Array(client.fetch_contacts(record.external_id)).filter_map { |contact| contact_payload(contact) }
    groups = Array(client.fetch_all_groups(record.external_id, get_participants: false)).map { |group| group_payload(group) }
    render json: { contacts: contacts, groups: groups }
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp Local Connection] audience failed: #{e.class}: #{e.message}")
    render json: { error: 'Could not load WhatsApp contacts and groups. Please try again.' }, status: :unprocessable_entity
  end

  def show
    render json: public_payload(Whatsapp::TenantSync.new(Current.account).connection(@connection.id))
  rescue Whatsapp::NumberRegistry::DuplicateNumberError => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp Local Connection] show failed: #{e.class}: #{e.message}")
    render json: { error: 'Could not load the WhatsApp connection status. Please try again.' }, status: :unprocessable_entity
  end

  def reconnect
    render json: public_payload(Whatsapp::TenantSync.new(Current.account).reconnect(@connection.id))
  rescue Whatsapp::NumberRegistry::DuplicateNumberError => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp Local Connection] reconnect failed: #{e.class}: #{e.message}")
    render json: { error: 'Could not refresh the WhatsApp connection. Please try again.' }, status: :unprocessable_entity
  end

  def disconnect
    render json: public_payload(Whatsapp::TenantSync.new(Current.account).disconnect_connection(@connection.id))
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp Local Connection] disconnect failed: #{e.class}: #{e.message}")
    render json: { error: 'Could not disconnect the WhatsApp session. Please try again.' }, status: :unprocessable_entity
  end

  def destroy
    Whatsapp::TenantSync.new(Current.account).destroy_connection(@connection.id)
    head :no_content
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp Local Connection] destroy failed: #{e.class}: #{e.message}")
    render json: { error: 'Could not remove the WhatsApp connection. Please try again.' }, status: :unprocessable_entity
  end

  private

  def fetch_connection
    @connection = WhatsappConnection.where(account_id: Current.account.id).find(params[:id])
  end

  def fetch_inbox
    @inbox = Current.account.inboxes.find(params[:inbox_id])
    authorize @inbox, :show?
  end

  def authorize_inbox
    authorize @connection.inbox, :update?
  end

  # Internal backend/provider identifiers are not part of the dashboard contract.
  def public_payload(data)
    payload = data.deep_dup
    payload['connection'] = payload['connection'].except('backend') if payload['connection'].is_a?(Hash)
    payload
  end

  def group_payload(group)
    {
      'id' => group['id'],
      'name' => group['subject'].presence || group['name'].presence || group['id'],
      'size' => group['size'],
      'picture_url' => group['pictureUrl']
    }
  end

  def contact_payload(contact)
    value = contact['remoteJid'].presence || contact['id']
    return if value.blank? || contact['isGroup'] == true

    {
      'value' => value,
      'label' => contact['pushName'].presence || value,
      'picture_url' => contact['profilePicUrl']
    }
  end

  def disconnected_payload(inbox)
    {
      'connection' => {
        'inbox_id' => inbox.id,
        'inbox_name' => inbox.name,
        'status' => 'disconnected',
        'phone_number' => nil
      },
      'qr' => nil,
      'status' => 'disconnected'
    }
  end
end
