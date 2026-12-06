module McpServer
  # Who is calling, and everything a tool may reach. Built once per tool call
  # from the verified token.
  class Caller
    attr_reader :user

    def self.from(auth_info)
      new(User.find(auth_info.subject))
    end

    def initialize(user)
      @user = user
    end

    # A blank name is the personal cookbook. Otherwise the name is compared,
    # ignoring case and accents, with each cookbook's stored and shown name.
    def cookbook!(name)
      return user.personal_cookbook if name.blank?

      wanted = SearchFold.call(name.strip)
      matches = cookbooks.select { |cookbook| [ cookbook.name, cookbook.display_name ].any? { SearchFold.call(it) == wanted } }
      return matches.first if matches.one?

      names = cookbooks.map(&:display_name)
      message = if matches.none?
        "No cookbook named \"#{name}\". Cookbooks: #{names.join(", ")}."
      else
        "More than one cookbook is named \"#{name}\". Rename one in MainCourse to tell them apart."
      end
      raise Tool::Refusal.new(:unknown_cookbook, message, cookbooks: names)
    end

    # Recipes in every cookbook the user belongs to, or in the named one.
    def recipes(cookbook_name = nil)
      Recipe.where(cookbook: cookbook_name.blank? ? user.cookbooks : cookbook!(cookbook_name)).includes(:cookbook)
    end

    def recipe!(id)
      recipes.find_by(id:) || raise(Tool::Refusal.new(:recipe_not_found, "No recipe with id #{id} in your cookbooks."))
    end

    private
      def cookbooks
        @cookbooks ||= user.cookbooks.order(personal: :desc, id: :asc).to_a
      end
  end
end
