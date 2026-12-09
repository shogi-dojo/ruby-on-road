# frozen_string_literal: true

# Spinoff: Sequel's dataset API, cut down to what compiles with Spinel. Datasets are
# immutable and chainable, build SQL with ? placeholders, and run through prepared
# statements that are cached per SQL text. There is no metaprogramming: no
# method_missing, no string eval, no runtime extend, so the same code runs on CRuby
# and as a native binary.
#
#   DB = Spinoff::Database.new(Road::SQLite.new("app.sqlite3"))
#   items = DB[:items]
#   id = items.insert(name: "Pen", price: 120)
#   items.where(id: id).first                  # => {"id" => 1, "name" => "Pen", "price" => 120}
#   items.where(status: "active").exclude(price: nil).order(:name, Spinoff.desc(:price)).limit(10).all
#   items.where("price > ?", 100).count
#   items.where(id: [1, 2, 3]).update(status: "sold")   # => rows changed
#   items.where(id: 2).sql                     # => SELECT * FROM "items" WHERE ("id" = 2)
#
# The connection is any object with prepare(sql), exec(sql), last_insert_id and
# changes, whose statements have reset, bind_int/bind_float/bind_text/bind_null, step,
# column_count, column_name, column_type, int, float and text (Road::SQLite).
# Row values are Integer, Float, String or nil, keyed by column name.
module Spinoff
  VERSION = "0.1.0"

  class Error < StandardError
  end

  # SQLite's column type numbers (sqlite3_column_type). Not named INTEGER/FLOAT/NULL:
  # Spinel 300660eb1 miscompiles `when X` when another namespace (Road::SQLite) also
  # defines X; fixed on Spinel master b0c011c47 (docs/sequel-on-spinel.md).
  COLUMN_INTEGER = 1
  COLUMN_FLOAT = 2
  COLUMN_NULL = 5

  # A column in ORDER BY, ascending or descending.
  class Order
    attr_reader :column, :descending

    def initialize(column, descending)
      @column = column
      @descending = descending
    end

    def to_sql = descending ? "#{Spinoff.quote(column)} DESC" : Spinoff.quote(column)
  end

  def self.asc(column) = Order.new(column, false)
  def self.desc(column) = Order.new(column, true)

  # "name" with embedded double quotes doubled.
  def self.quote(name)
    "\"#{name.to_s.gsub("\"", "\"\"")}\""
  end

  # A value as an SQL literal, for Dataset#sql and logs. Queries themselves bind values.
  def self.literal(value)
    case value
    when nil then "NULL"
    when true then "1"
    when false then "0"
    when Integer, Float then value.to_s
    else "'#{value.to_s.gsub("'", "''")}'"
    end
  end

  class Database
    def initialize(connection)
      @connection = connection
      @statements = {}
    end

    def [](table) = Dataset.new(self, table.to_s)

    # Runs SQL without rows (DDL, PRAGMA, several statements).
    def run(sql)
      @connection.exec(sql)
      nil
    end

    # Runs the block in a transaction: COMMIT when it returns, ROLLBACK when it raises.
    def transaction
      @connection.exec("BEGIN")
      result = yield
      @connection.exec("COMMIT")
      result
    rescue StandardError => e
      @connection.exec("ROLLBACK")
      raise e
    end

    # Each row of sql with binds, as a Hash keyed by column name.
    def each_row(sql, binds)
      st = statement(sql, binds)
      names = nil
      while st.step
        names ||= (0...st.column_count).map { |i| st.column_name(i) }
        row = {}
        names.each_with_index { |name, i| row[name] = value_at(st, i) }
        yield row
      end
      st.reset
      nil
    end

    # The first column of the first row, or nil.
    def single_value(sql, binds)
      st = statement(sql, binds)
      value = st.step ? value_at(st, 0) : nil
      st.reset
      value
    end

    # Runs a statement without rows; returns the rows changed.
    def write(sql, binds)
      st = statement(sql, binds)
      st.step
      st.reset
      @connection.changes
    end

    def last_insert_id = @connection.last_insert_id

    private

    def statement(sql, binds)
      st = (@statements[sql] ||= @connection.prepare(sql))
      st.reset
      binds.each_with_index do |value, i|
        case value
        when nil then st.bind_null(i + 1)
        when true then st.bind_int(i + 1, 1)
        when false then st.bind_int(i + 1, 0)
        when Integer then st.bind_int(i + 1, value)
        when Float then st.bind_float(i + 1, value)
        else st.bind_text(i + 1, value.to_s)
        end
      end
      st
    end

    def value_at(st, i)
      case st.column_type(i)
      when COLUMN_INTEGER then st.int(i)
      when COLUMN_FLOAT then st.float(i)
      when COLUMN_NULL then nil
      else st.text(i)
      end
    end
  end

  # A query on one table. Every method that narrows it returns a new Dataset.
  class Dataset
    attr_reader :table

    def initialize(db, table, columns = [], conditions = [], binds = [], orders = [], limit = nil, offset = nil)
      @db = db
      @table = table
      @columns = columns
      @conditions = conditions
      @binds = binds
      @orders = orders
      @limit = limit
      @offset = offset
    end

    # where(id: 1, status: "active"), where(id: [1, 2]), where(note: nil),
    # where("price > ? AND price < ?", 100, 200)
    def where(conditions = nil, *args)
      return where_sql(conditions, args) if conditions.is_a?(String)
      filtered(conditions, false)
    end

    # The negation of where for a Hash: exclude(a: 1, b: 2) is NOT (a = 1 AND b = 2).
    def exclude(conditions) = filtered(conditions, true)

    def select(*columns) = copy(columns: columns.map { |c| Spinoff.quote(c) })

    # order(:name), order(:name, Spinoff.desc(:price)). Replaces any earlier order.
    def order(*columns)
      copy(orders: columns.map { |c| c.is_a?(Order) ? c.to_sql : Spinoff.quote(c) })
    end

    def limit(count, offset = nil) = copy(limit: count, offset: offset || @offset)
    def offset(count) = copy(offset: count)

    def all
      rows = []
      each { |row| rows << row }
      rows
    end

    def each(&block)
      @db.each_row(select_sql, @binds, &block)
      self
    end

    def first
      found = nil
      @db.each_row(limit(1).select_sql, @binds) { |row| found ||= row }
      found
    end

    def count = @db.single_value("SELECT count(*) FROM (#{select_sql})", @binds)

    # The value of one column in the first row.
    def get(column) = @db.single_value(select(column).limit(1).select_sql, @binds)

    def empty? = @db.single_value("SELECT 1 FROM (#{select_sql}) LIMIT 1", @binds).nil?

    # Inserts one row; returns its rowid.
    def insert(values)
      columns = values.keys.map { |k| Spinoff.quote(k) }
      marks = Array.new(values.size, "?").join(", ")
      @db.write("INSERT INTO #{Spinoff.quote(@table)} (#{columns.join(", ")}) VALUES (#{marks})", values.values)
      @db.last_insert_id
    end

    # Updates the rows this dataset selects; returns how many changed.
    def update(values)
      sets = values.keys.map { |k| "#{Spinoff.quote(k)} = ?" }
      @db.write("UPDATE #{Spinoff.quote(@table)} SET #{sets.join(", ")}#{where_clause}", values.values + @binds)
    end

    # Deletes the rows this dataset selects; returns how many.
    def delete = @db.write("DELETE FROM #{Spinoff.quote(@table)}#{where_clause}", @binds)

    # The SELECT with ? placeholders, as it is prepared.
    def select_sql
      sql = +"SELECT #{@columns.empty? ? "*" : @columns.join(", ")} FROM #{Spinoff.quote(@table)}#{where_clause}"
      sql << " ORDER BY #{@orders.join(", ")}" unless @orders.empty?
      sql << " LIMIT #{@limit}" if @limit
      sql << " LIMIT -1" if @offset && !@limit
      sql << " OFFSET #{@offset}" if @offset
      sql
    end

    # The SELECT with its values written in as literals, for reading and logs.
    def sql
      i = -1
      select_sql.gsub("?") { Spinoff.literal(@binds[i += 1]) }
    end

    private

    def where_clause = @conditions.empty? ? "" : " WHERE #{@conditions.join(" AND ")}"

    def where_sql(fragment, args)
      copy(conditions: @conditions + ["(#{fragment})"], binds: @binds + args)
    end

    def filtered(conditions, negate)
      parts = []
      binds = []
      conditions.each do |column, value|
        name = Spinoff.quote(column)
        case value
        when nil then parts << "#{name} IS NULL"
        when Array
          parts << "#{name} IN (#{Array.new(value.size, "?").join(", ")})"
          binds.concat(value)
        else
          parts << "#{name} = ?"
          binds << value
        end
      end
      return self if parts.empty?
      clause = negate ? "NOT (#{parts.join(" AND ")})" : "(#{parts.join(" AND ")})"
      copy(conditions: @conditions + [clause], binds: @binds + binds)
    end

    def copy(columns: @columns, conditions: @conditions, binds: @binds, orders: @orders, limit: @limit, offset: @offset)
      Dataset.new(@db, @table, columns, conditions, binds, orders, limit, offset)
    end
  end
end
