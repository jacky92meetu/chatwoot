require 'rails_helper'

RSpec.describe Ai::RagMediaReader do
  let(:account) { create(:account) }

  it 'does not fetch media when the matching switch is disabled' do
    reader = described_class.new(cfg: { settings: {} }, account_id: account.id,
                                 settings: { 'video_enabled' => false, 'audio_enabled' => false })

    expect(reader.describe_url(url: 'https://www.youtube.com/watch?v=abc', kind: 'video')).to be_nil
  end

  it 'extracts text from a multimodal response' do
    expect(Ai::OpenRouter.response_text(
             'output' => [{ 'content' => [{ 'type' => 'output_text', 'text' => 'Transcript text' }] }]
           )).to eq('Transcript text')
  end
end
