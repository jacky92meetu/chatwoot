namespace :ai do
  desc 'Run the account RAG evaluation dataset'
  task :rag_eval, [:account_id] => :environment do |_task, args|
    account_id = Integer(args[:account_id], 10)
    run = Ai::RagEvaluation.new(account_id: account_id).run!
    puts JSON.pretty_generate(run.as_json(only: %i[id account_id package_slug status metrics started_at finished_at]))
  end
end
