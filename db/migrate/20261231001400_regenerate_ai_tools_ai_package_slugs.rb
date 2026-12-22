class RegenerateAiToolsAiPackageSlugs < ActiveRecord::Migration[7.2]
  def up
    packages = AiToolsAiPackage.order(:position, :id).to_a
    mismatched = packages.select { |package| package.slug != base_slug(package.name) }

    # Park mismatched slugs first so freed names (e.g. "pro") become available again.
    mismatched.each { |package| package.update_columns(slug: "tmp-#{package.id}") }

    mismatched.each do |package|
      base = base_slug(package.name)
      taken = AiToolsAiPackage.where.not(id: package.id).pluck(:slug)
      slug = base
      suffix = 2
      while taken.include?(slug)
        slug = "#{base}-#{suffix}"
        suffix += 1
      end
      package.update_columns(slug: slug)
    end
  end

  def down
    # Slug regeneration is not reversible; previous slugs are not meaningful.
  end

  private

  def base_slug(name)
    name.to_s.parameterize.presence || 'package'
  end
end
