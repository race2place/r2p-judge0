require "rails_helper"

RSpec.describe R2p::Archive do
  def fixture(name)
    File.binread(Rails.root.join("spec/fixtures/r2p/#{name}.zip"))
  end

  it "accepts only the approved source layout" do
    expect(described_class.new(fixture(54), 54).files.keys).to eq(%w[main.cpp helper.cpp])
    expect { described_class.new(fixture(54), 71).files }.to raise_error(described_class::Invalid)
  end

  it "rejects traversal, excess expansion, corruption and truncated data" do
    expect { described_class.new(fixture("unsafe"), 54).files }.to raise_error(described_class::Invalid)
    expect { described_class.new(fixture("oversized"), 54).files }.to raise_error(described_class::TooLarge)
    bytes = fixture(54)
    bytes.setbyte(39, bytes.getbyte(39) ^ 1)
    expect { described_class.new(bytes, 54).files }.to raise_error(described_class::Invalid)
    expect { described_class.new(bytes[0..-2], 54).files }.to raise_error(described_class::Invalid)
  end

  it "rejects links, encrypted files and conflicting directory records" do
    bytes = fixture(54)
    central = bytes.index("PK\x01\x02")
    link = bytes.dup
    link[central + 38, 4] = [0120777 << 16].pack("V")
    encrypted = bytes.dup
    encrypted.setbyte(central + 8, 1)
    mismatch = bytes.dup
    mismatch.setbyte(30, 65)
    [link, encrypted, mismatch].each do |archive|
      expect { described_class.new(archive, 54).files }.to raise_error(described_class::Invalid)
    end
  end
end
