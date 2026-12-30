# Check OCI digests and compare the single executable with the local build.
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use JSON::PP qw(decode_json);
use File::Temp qw(tempfile);

my ($archive, $binary) = @ARGV;
sub read_all {
    my ($fh) = @_;
    local $/;
    my $bytes = <$fh>;
    close $fh or die "Read failed";
    return $bytes;
}
sub tar {
    open my $fh, '-|', 'tar', @_ or die "Cannot start tar";
    return read_all($fh);
}
sub blob {
    my ($desc) = @_;
    $desc->{digest} =~ /\Asha256:([a-f0-9]{64})\z/ or die "Bad digest";
    my $hash = $1;
    my $bytes = tar('-xOf', $archive, "blobs/sha256/$hash");
    die "Blob mismatch" unless length($bytes) == $desc->{size} && sha256_hex($bytes) eq $hash;
    return $bytes;
}
my $index = decode_json(tar('-xOf', $archive, 'index.json'));
die "Expected one manifest" unless @{$index->{manifests}} == 1;
my $manifest = decode_json(blob($index->{manifests}[0]));
die "Expected one layer" unless @{$manifest->{layers}} == 1;
my $image = decode_json(blob($manifest->{config}));
my $entry = $image->{config}{Entrypoint};
die "Invalid platform or entry point" unless $image->{os} eq 'linux' &&
    $image->{architecture} eq 'amd64' && @$entry == 1 && $entry->[0] eq '/workstation';
my ($fh, $layer) = tempfile(UNLINK => 1);
print $fh blob($manifest->{layers}[0]) or die "Write failed";
close $fh or die "Close failed";
die "Unexpected files" unless tar('-tf', $layer) eq "workstation\n";
open my $source, '<', $binary or die "Cannot read executable";
die "Binary mismatch" unless tar('-xOf', $layer, 'workstation') eq read_all($source);
