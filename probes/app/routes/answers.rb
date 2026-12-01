module Answers
  def answer_text
    opts.fetch(:database)[:answers].where(id: 1).get(:value).to_s
  end
end
