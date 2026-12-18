describe RSMP::Supervisor::Modules::Configuration do
  it 'inherits the default SXL map while retaining the site override' do
    settings = {
      'default' => { 'sxls' => { 'tlc' => '1.2.1' } },
      'sites' => { 'TLC001' => { 'type' => 'tlc' } }
    }
    supervisor = RSMP::Supervisor.new(supervisor_settings: settings, log_settings: { 'active' => false })
    effective = supervisor.site_id_to_site_setting('TLC001')
    expect(effective['sxls']).to be == [{ 'name' => 'tlc', 'version' => '1.2.1' }]
    expect(effective['type']).to be == 'tlc'
    expect(settings.fetch('sites').fetch('TLC001')).to be == { 'type' => 'tlc' }
  end
end
