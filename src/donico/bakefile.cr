require "ecr"

require "./hcl"
require "./image"
require "./ruby_list"

module Donico
  # Writer of docker-bake.hcl: one build target per row, which loads the
  # image into the daemon under its build tag. There is no push target:
  # `push` publishes that very image (see Tasks::Push), it builds nothing.
  class Bakefile
    def self.render(images : Array(Image)) : String
      new(images).to_s
    end

    def initialize(@images : Array(Image))
    end

    ECR.def_to_s "#{__DIR__}/bakefile.ecr"

    private def secrets?(image : Image) : Bool
      !(image.entry.secret_envs.empty? && image.entry.secret_files.empty?)
    end
  end
end
