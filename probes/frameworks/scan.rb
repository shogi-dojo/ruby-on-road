# Spike: count constructs Spinel refuses or limits, per library directory.
require "prism"

DYNAMIC_DEF = %i[define_method define_singleton_method instance_method method public_method]
class Scan < Prism::Visitor
  attr_reader :counts
  def initialize = @counts = Hash.new(0)
  def literal?(node) = node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)
  def bump(key) = @counts[key] += 1

  def visit_call_node(node)
    args = node.arguments&.arguments || []
    case node.name
    when :class_eval, :module_eval, :instance_eval
      bump(args.first && !node.block ? "string #{node.name}" : "block #{node.name}") if args.any? || node.block
    when :eval, :binding, :method_missing then bump(node.name.to_s) if node.receiver.nil?
    when *DYNAMIC_DEF then bump(literal?(args.first) ? "#{node.name} literal" : "#{node.name} computed") if args.any?
    when :send, :public_send, :__send__ then bump("send computed") unless literal?(args.first)
    when :const_set, :const_get, :instance_variable_set, :instance_variable_get, :class_variable_set then bump(node.name.to_s)
    when :new then bump("#{node.receiver.slice}.new") if %w[Class Module].include?(node.receiver&.slice)
    when :DelegateClass then bump("DelegateClass")
    when :require, :require_relative, :autoload
      bump("#{node.name} computed") if node.receiver.nil? && args.any? && !args.all? { |a| literal?(a) || a.is_a?(Prism::SymbolNode) }
    when :extend, :include, :prepend
      bump("#{node.name} non-constant") if args.any? { |a| !a.is_a?(Prism::ConstantReadNode) && !a.is_a?(Prism::ConstantPathNode) }
    end
    super
  end

  def visit_def_node(node)
    bump("def method_missing") if node.name == :method_missing
    super
  end
end

ARGV.each do |dir|
  scan = Scan.new
  files = Dir["#{dir}/**/*.rb"]
  lines = 0
  files.each do |f|
    src = File.read(f, encoding: "UTF-8")
    lines += src.count("\n")
    Prism.parse(src).value.accept(scan)
  end
  total = scan.counts.reject { |k, _| k.start_with?("block ") || k.end_with?(" literal") }.sum { |_, v| v }
  puts({lib: File.basename(File.dirname(dir)), files: files.size, lines: lines, risky: total,
        counts: scan.counts.sort_by { |_, v| -v }.to_h}.inspect)
end
