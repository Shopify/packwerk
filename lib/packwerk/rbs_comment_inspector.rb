# typed: strict
# frozen_string_literal: true

require "parser"

module Packwerk
  # Extracts constant references from inline RBS type annotations, which live in comments and are
  # therefore invisible to the AST:
  #
  #   #: (Sales::Order order) -> Timeline::Entry
  #   #: (
  #   #|   Sales::Order order
  #   #| ) -> Timeline::Entry
  #   attr_reader :order #: Sales::Order
  #   order = record #: as Sales::Order
  #   # @requires_ancestor: Sales::Order
  #
  # Annotations that fail to parse are ignored; reporting malformed types is the type checker's job.
  class RbsCommentInspector
    class << self
      #: -> void
      def load_rbs!
        require "rbs"
      rescue LoadError
        raise LoadError, "The `parse_rbs_comments` option requires the `rbs` gem. Add it to your Gemfile."
      end
    end

    ANNOTATION_PREFIXES = ["#:", "# @requires_ancestor:"].freeze #: Array[String]
    CONTINUATION_PREFIX = "#|" #: String
    CAST_PREFIX = /\A\s*(?:self\s+)?as(?=\s)/ #: Regexp
    private_constant :ANNOTATION_PREFIXES, :CONTINUATION_PREFIX, :CAST_PREFIX

    #: (Array[Parser::Source::Comment] comments, root_node: AST::Node?, relative_file: String) -> Array[UnresolvedReference]
    def references_from_comments(comments, root_node:, relative_file:)
      annotations = annotations_from(comments)
      return [] if annotations.empty?

      namespaces = root_node ? namespace_ranges(root_node) : []

      annotations.flat_map do |annotation|
        namespace_path = namespace_path_at(annotation.fetch(0).location.expression.begin_pos, namespaces)

        type_name_locations(annotation).map do |constant_name, location|
          UnresolvedReference.new(
            constant_name: constant_name,
            namespace_path: namespace_path,
            relative_path: relative_file,
            source_location: location,
          )
        end
      end
    end

    private

    # Groups each annotation comment with the `#|` continuation lines that immediately follow it.
    #: (Array[Parser::Source::Comment] comments) -> Array[Array[Parser::Source::Comment]]
    def annotations_from(comments)
      annotations = [] #: Array[Array[Parser::Source::Comment]]

      comments.each do |comment|
        text = comment.text

        if ANNOTATION_PREFIXES.any? { |prefix| text.start_with?(prefix) }
          annotations << [comment]
        elsif text.start_with?(CONTINUATION_PREFIX)
          annotation = annotations.last
          annotation << comment if annotation && annotation.last&.location&.line == comment.location.line - 1
        end
      end

      annotations
    end

    # Rebuilds the annotation as RBS source in which every type keeps the line and column it has in
    # the Ruby file (relative to the annotation's first line), so RBS locations map straight back.
    #: (Array[Parser::Source::Comment] annotation) -> String
    def rbs_source(annotation)
      source = annotation.map do |comment|
        text = comment.text
        prefix = ANNOTATION_PREFIXES.find { |p| text.start_with?(p) } || CONTINUATION_PREFIX
        (" " * (comment.location.column + prefix.length)) + text.delete_prefix(prefix)
      end.join("\n")

      source.sub(CAST_PREFIX) { |cast| " " * cast.length }
    end

    #: (Array[Parser::Source::Comment] annotation) -> Array[[String, Node::Location]]
    def type_name_locations(annotation)
      source = rbs_source(annotation)
      first_line = annotation.fetch(0).location.line
      names = [] #: Array[[String, Node::Location]]

      types_in(source).each { |type| collect_type_names(type, first_line, names) }

      names
    end

    #: (String source) -> Array[untyped]
    def types_in(source)
      if source.include?("->")
        method_type = parse_method_type(source)
        if method_type
          bounds = method_type.type_params.flat_map { |param| [param.upper_bound, param.default_type] }
          return bounds.compact + method_type.each_type.to_a
        end
      end

      [parse_type(source)].compact
    end

    #: (String source) -> RBS::MethodType?
    def parse_method_type(source)
      RBS::Parser.parse_method_type(source, require_eof: true)
    rescue RBS::ParsingError
      nil
    end

    #: (String source) -> untyped
    def parse_type(source)
      RBS::Parser.parse_type(source, require_eof: true)
    rescue RBS::ParsingError
      nil
    end

    #: (untyped type, Integer first_line, Array[[String, Node::Location]] names) -> void
    def collect_type_names(type, first_line, names)
      case type
      when RBS::Types::ClassInstance, RBS::Types::ClassSingleton
        location = type.location
        if location
          names << [type.name.to_s, Node::Location.new(first_line + location.start_line - 1, location.start_column)]
        end
      end

      type.each_type { |child| collect_type_names(child, first_line, names) } if type.respond_to?(:each_type)
    end

    # Source ranges of every class and module, outermost first, paired with the namespace path
    # inside them in the format NodeHelpers.enclosing_namespace_path uses.
    #: (AST::Node node, ?Array[String] path, ?Array[[Integer, Integer, Array[String]]] ranges) -> Array[[Integer, Integer, Array[String]]]
    def namespace_ranges(node, path = [], ranges = [])
      if NodeHelpers.class?(node) || NodeHelpers.module?(node)
        path += [NodeHelpers.class_or_module_name(node)]
        expression = node #: as Parser::AST::Node
          .location.expression
        ranges << [expression.begin_pos, expression.end_pos, path]
      end

      NodeHelpers.each_child(node) { |child| namespace_ranges(child, path, ranges) }

      ranges
    end

    #: (Integer position, Array[[Integer, Integer, Array[String]]] namespaces) -> Array[String]
    def namespace_path_at(position, namespaces)
      innermost = namespaces.reverse_each.find do |begin_pos, end_pos, _path|
        position >= begin_pos && position < end_pos
      end

      innermost ? innermost[2] : []
    end
  end

  private_constant :RbsCommentInspector
end
