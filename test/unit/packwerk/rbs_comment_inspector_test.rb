# typed: true
# frozen_string_literal: true

require "test_helper"

module Packwerk
  class RbsCommentInspectorTest < Minitest::Test
    setup do
      RbsCommentInspector.load_rbs!
    end

    test "extracts constants from a method signature" do
      references = references_in(<<~RUBY)
        #: (Sales::Order order, ?Integer limit) -> Timeline::Entry
        def build(order, limit = nil); end
      RUBY

      assert_equal ["Sales::Order", "Integer", "Timeline::Entry"], references.map(&:constant_name)
    end

    test "reports the location of each type name in the comment" do
      references = references_in(<<~RUBY)
        class Foo
          #: (Sales::Order) -> void
          def build(order); end
        end
      RUBY

      location = references.first.source_location
      assert_equal 2, location.line
      assert_equal 6, location.column
    end

    test "joins multi-line signatures written with #| continuation lines" do
      references = references_in(<<~RUBY)
        #: (
        #|   Sales::Order order,
        #|   Timeline::Entry entry
        #| ) -> void
        def build(order, entry); end
      RUBY

      assert_equal ["Sales::Order", "Timeline::Entry"], references.map(&:constant_name)
      assert_equal [2, 3], references.map { |reference| reference.source_location.line }
      assert_equal [5, 5], references.map { |reference| reference.source_location.column }
    end

    test "ignores #| lines that do not continue an annotation" do
      references = references_in(<<~RUBY)
        #: -> void
        def build; end

        #| (Sales::Order) -> void
        def other; end
      RUBY

      assert_empty references
    end

    test "extracts constants from nested types" do
      references = references_in(<<~RUBY)
        #: (Array[Sales::Order], ^(Payment) -> Receipt, { key: Customer }, [Tax, Fee]) { (Item) -> void } -> singleton(Report)?
        def build(orders, callback, options, pair, &block); end
      RUBY

      assert_equal(
        ["Array", "Sales::Order", "Payment", "Receipt", "Customer", "Tax", "Fee", "Report", "Item"].sort,
        references.map(&:constant_name).sort,
      )
    end

    test "keeps top-level constants anchored" do
      references = references_in(<<~RUBY)
        #: (::Sales::Order) -> void
        def build(order); end
      RUBY

      assert_equal ["::Sales::Order"], references.map(&:constant_name)
    end

    test "ignores type variables, interfaces, aliases and base types" do
      references = references_in(<<~RUBY)
        #: [T] (T, _Each[T], untyped, bool, self, instance, top) -> my_alias
        def build(value, each, any, flag, me, inst, top); end
      RUBY

      assert_empty references
    end

    test "extracts type parameter bounds" do
      references = references_in(<<~RUBY)
        #: [T < Sales::Order] (T) -> T
        def build(order); end
      RUBY

      assert_equal ["Sales::Order"], references.map(&:constant_name)
    end

    test "extracts attribute, variable and constant type annotations" do
      references = references_in(<<~RUBY)
        #: Sales::Order
        attr_reader :order

        @entry = nil #: Timeline::Entry?
        LIMITS = {} #: Hash[Symbol, Quota]
      RUBY

      assert_equal ["Sales::Order", "Timeline::Entry", "Hash", "Symbol", "Quota"], references.map(&:constant_name)
    end

    test "extracts casts" do
      references = references_in(<<~RUBY)
        order = record #: as Sales::Order
        entry = self #: self as Timeline::Entry
        value = maybe #: as !nil
      RUBY

      assert_equal ["Sales::Order", "Timeline::Entry"], references.map(&:constant_name)
    end

    test "extracts @requires_ancestor annotations" do
      references = references_in(<<~RUBY)
        # @requires_ancestor: Sales::Order
        module Orderable; end
      RUBY

      assert_equal ["Sales::Order"], references.map(&:constant_name)
    end

    test "ignores ordinary comments, rdoc directives and malformed annotations" do
      references = references_in(<<~RUBY)
        # Sales::Order is mentioned in prose
        def build #:nodoc:
        end

        #: (Sales::Order -> void
        def broken(order); end
      RUBY

      assert_empty references
    end

    test "records the namespace the annotation appears in" do
      references = references_in(<<~RUBY)
        #: -> Root
        def top; end

        module Sales
          class Order::Builder
            #: -> Order
            def build; end
          end

          #: -> Payment
          def pay; end
        end
      RUBY

      assert_equal(
        [["Root", []], ["Order", ["Sales", "Order::Builder"]], ["Payment", ["Sales"]]],
        references.map { |reference| [reference.constant_name, reference.namespace_path] },
      )
    end

    test "returns no references for a file without annotations" do
      assert_empty references_in("class Foo; end")
    end

    private

    def references_in(source)
      root_node, comments = Parsers::Ruby.new.call_with_comments(io: StringIO.new(source))
      RbsCommentInspector.new.references_from_comments(comments, root_node: root_node, relative_file: "foo.rb")
    end
  end
end
