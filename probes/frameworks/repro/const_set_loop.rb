# roda/response.rb shape: const_set in a class-body loop.
module Headers
  downcase = true
  %w'Content-Type Content-Length'.each do |value|
    value = value.downcase if downcase
    const_set(value.tr('-', '_').upcase!.to_sym, value.freeze)
  end
end
p Headers::CONTENT_TYPE, Headers::CONTENT_LENGTH
