# typed: strict
# frozen_string_literal: true

module Packwerk
  # Processes a single node in an abstract syntax tree (AST) using the provided checkers.
  class NodeProcessor
    #: (reference_extractor: ReferenceExtractor, relative_file: String) -> void
    def initialize(reference_extractor:, relative_file:)
      @reference_extractor = reference_extractor
      @relative_file = relative_file
    end

    #: (Parser::AST::Node node, Array[Parser::AST::Node] ancestors) -> UnresolvedReference?
    def call(node, ancestors)
      return unless NodeHelpers.method_call?(node) || NodeHelpers.constant?(node)

      @reference_extractor.reference_from_node(node, ancestors: ancestors, relative_file: @relative_file)
    end

    #: (Array[Parser::Source::Comment] comments) -> Array[UnresolvedReference]
    def references_from_comments(comments)
      @reference_extractor.references_from_rbs_comments(comments, relative_file: @relative_file)
    end
  end

  private_constant :NodeProcessor
end
