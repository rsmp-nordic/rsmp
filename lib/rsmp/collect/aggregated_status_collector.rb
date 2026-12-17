module RSMP
  # Class for waiting for an aggregated status response
  class AggregatedStatusCollector < Collector
    def initialize(proxy, options = {})
      super(proxy, options.merge(
        filter: RSMP::Filter.new(outgoing: false, type: 'AggregatedStatus', component: options[:component]),
        title: 'aggregated status'
      ))
    end
  end
end
