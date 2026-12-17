# frozen_string_literal: true

require "rails_helper"

describe DiscourseIndexNow::Client do
  let(:key) { "a" * 32 }
  let(:urls) { %w[https://forum.example.com/t/hello/1 https://forum.example.com/t/hello/1?tl=es] }

  before do
    SiteSetting.indexnow_api_key = key
    allow(Discourse).to receive(:base_url).and_return("https://forum.example.com")
    allow(Discourse).to receive(:current_hostname).and_return("forum.example.com")
  end

  let(:endpoint) { DiscourseIndexNow::Client::ENDPOINT }

  it "submits a batch as JSON" do
    stub =
      stub_request(:post, endpoint).with(
        headers: {
          "Content-Type" => "application/json",
        },
        body: described_class.payload(urls).to_json,
      ).to_return(status: 202)

    expect(described_class.submit_batch(urls)).to eq(success: true, status: 202)
    expect(stub).to have_been_requested.once
  end

  it "accepts a 200 response" do
    stub_request(:post, endpoint).to_return(status: 200)

    expect(described_class.submit_batch(urls)).to eq(success: true, status: 200)
  end

  it "builds the keyLocation and urlList for a batch" do
    payload = JSON.parse(described_class.payload(urls).to_json)

    expect(payload["host"]).to eq("forum.example.com")
    expect(payload["key"]).to eq(key)
    expect(payload["keyLocation"]).to eq("https://forum.example.com/#{key}.txt")
    expect(payload["urlList"]).to eq(urls)
  end

  it "treats non-success HTTP responses as failures" do
    stub_request(:post, endpoint).to_return(status: 422)

    expect(described_class.submit_batch(urls)).to eq(success: false, status: 422, error: "HTTP 422")
  end

  it "returns Retry-After for a 429 response" do
    stub_request(:post, endpoint).to_return(status: 429, headers: { "Retry-After" => "120" })

    expect(described_class.submit_batch(urls)).to eq(
      success: false,
      status: 429,
      error: "HTTP 429",
      retry_after: 120,
    )
  end

  it "reads a lower-case retry-after header" do
    stub_request(:post, endpoint).to_return(status: 429, headers: { "retry-after" => "30" })

    expect(described_class.submit_batch(urls)[:retry_after]).to eq(30)
  end

  it "accepts an HTTP date in Retry-After" do
    freeze_time(Time.utc(2026, 1, 1, 12, 0, 0)) do
      stub_request(:post, endpoint).to_return(
        status: 429,
        headers: {
          "Retry-After" => "Thu, 01 Jan 2026 12:02:00 GMT",
        },
      )

      expect(described_class.submit_batch(urls)[:retry_after]).to eq(120)
    end
  end

  it "rejects batches larger than the IndexNow limit" do
    expect {
      described_class.submit_batch(Array.new(10_001) { |i| "https://example.com/#{i}" })
    }.to raise_error(DiscourseIndexNow::Client::SubmissionError)
  end

  it "converts a timeout into a failure result" do
    stub_request(:post, endpoint).to_raise(Net::OpenTimeout.new("timed out"))

    expect(described_class.submit_batch(urls)).to eq(success: false, error: "timed out")
  end

  it "converts a connection failure into a retryable result" do
    stub_request(:post, endpoint).to_raise(Errno::ECONNREFUSED.new("proxy unavailable"))

    result = described_class.submit_batch(urls)
    expect(result[:success]).to eq(false)
    expect(result[:error]).to include("proxy unavailable")
    expect(result).not_to have_key(:status)
  end
end
