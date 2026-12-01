require "../env"
require "../image"
require "../runner"

module Donico
  module Tasks
    # Publishes the image `build` loaded into the daemon and `test` checked:
    # it is tagged with every registry tag of the row, each tag is pushed,
    # and the registry tags are removed from the daemon again. Nothing is
    # built here. Building again at this point, as the bake push target did,
    # published another image whenever the base image had moved since
    # `build`: one no test ever saw.
    #
    # The registry tags do not stay in the daemon, pushed or not, interrupted
    # or not: a later `docker run` of that name, without a pull, would run
    # this copy for ever. A multi-platform image needs the containerd image
    # store, as `build` already does to load it.
    class Push
      def initialize(@image : Image, @env : Env, @runner : Runner)
        # 0, or the number of the last INT/TERM received. Written by the signal
        # handler, possibly on another thread (-Dpreview_mt).
        @signal = Atomic(Int32).new(0)
        # 1 while the local tags are removed: a signal is then recorded but
        # not forwarded, or it would kill the very process that removes them.
        @cleaning = Atomic(Int32).new(0)
      end

      # 128 plus the signal number when INT or TERM was received; else the
      # status of the first `docker tag` or `docker push` that fails; else 0.
      # The removal of the local tags changes nothing to it.
      def run : Int32
        tagged = [] of String
        trap_signals
        code = begin
          status = publish(tagged)
          @cleaning.set(1)
          @runner.capture("docker", ["rmi"] + tagged) unless tagged.empty?
          status
        ensure
          reset_signals
        end

        received = @signal.get
        received != 0 ? 128 + received : code
      end

      # What the INT/TERM handlers do, callable without a real signal: record
      # it, then pass it on to the running docker, so it ends even when the
      # signal reached donico alone (a cancelled CI job).
      def handle_signal(signal : Signal) : Nil
        @signal.set(signal.value)
        @runner.forward(signal) if @cleaning.get == 0
      end

      # Every tag is set before anything is pushed: an image that was not
      # built here fails on the first of them, before the registry is reached.
      # A pushed tag that is the build tag itself (an image name may hold
      # slashes) is neither set nor recorded for removal: the image already
      # bears it, and it is `clean` that removes it.
      private def publish(tagged : Array(String)) : Int32
        tags = @image.prod_tags
        (tags - [@image.build_tag]).each do |tag|
          return 0 if @signal.get != 0
          code = @runner.system("docker", ["tag", @image.build_tag, tag])
          return code unless code.zero?
          tagged << tag
        end

        tags.each do |tag|
          return 0 if @signal.get != 0
          code = @runner.system("docker", ["push", tag])
          return code unless code.zero?
        end
        0
      end

      # Handlers rather than the default disposition, which would end donico
      # before the local tags are removed and leave the running docker behind.
      protected def trap_signals : Nil
        # ameba:disable Lint/SignalTrap
        Signal::INT.trap { |signal| handle_signal(signal) }
        # ameba:disable Lint/SignalTrap
        Signal::TERM.trap { |signal| handle_signal(signal) }
      end

      private def reset_signals : Nil
        Signal::INT.reset
        Signal::TERM.reset
      end
    end
  end
end
