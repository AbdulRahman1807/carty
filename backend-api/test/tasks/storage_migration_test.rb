require "test_helper"

class StorageMigrationTest < ActiveSupport::TestCase
  setup do
    @target = ActiveStorage::Blob.services.fetch("test_target")
    @blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("product-image-bytes"), filename: "p.jpg", content_type: "image/jpeg", service_name: "test")
  end

  teardown do
    # Delete only this test's file: parallel workers share the target directory.
    @target.delete(@blob.key)
  end

  test "copies files, verifies checksums, repoints blobs and keeps them downloadable" do
    result = StorageMigration.new(from: "test", to: "test_target").run

    assert_equal 0, result[:failed]
    assert_operator result[:copied], :>=, 1
    @blob.reload
    assert_equal "test_target", @blob.service_name
    assert @target.exist?(@blob.key)
    assert_equal "product-image-bytes", @blob.download
    assert ActiveStorage::Blob.services.fetch("test").exist?(@blob.key), "source files are never deleted"
  end

  test "re-running is safe and does not re-upload" do
    StorageMigration.new(from: "test", to: "test_target").run
    @blob.update_columns(service_name: "test") # simulate an interrupted run
    result = StorageMigration.new(from: "test", to: "test_target").run

    assert_equal 0, result[:failed]
    assert_operator result[:already_present], :>=, 1
    assert_equal "test_target", @blob.reload.service_name
  end

  test "a corrupted target copy is not repointed" do
    @target.upload(@blob.key, StringIO.new("tampered"))
    result = StorageMigration.new(from: "test", to: "test_target").run

    assert_operator result[:failed], :>=, 1
    assert_equal "test", @blob.reload.service_name
  end

  test "dry run changes nothing" do
    StorageMigration.new(from: "test", to: "test_target", dry_run: true).run
    assert_equal "test", @blob.reload.service_name
    assert_not @target.exist?(@blob.key)
  end
end
