#!/usr/local/apps/perl5/perls/current/bin/perl


use strict;
use warnings;
use CGI qw(:standard);

use lib '/usr/local/apps/perllib';
use Common;

use DBI;
use JSON;
use DateTime;
use MIME::Base64;

# --- CONFIGURATION ---
# --- LOAD DB CONFIG ---
require 'db_config.pl';
our ($oracle_dsn, $oracle_user, $oracle_pass);

# --- CGI SETUP ---
print header(-type => 'text/html', -charset => 'utf-8');

# --- GET QUERY PARAMS ---
my $q = CGI->new;
my $campaignid = $q->param('campaignid');
my $debug = $q->param('debug');
if (defined $debug && length $debug) {
    $debug = 1; # Enable debug mode
} else {
    $debug = 0; # Disable debug mode
}

my $inst = $q->param('inst');  # Defaults to production, can be set to 'test' for testing environment
$inst = 'prod' unless defined $inst && length $inst;


unless (defined $campaignid && length $campaignid) {
    print "<html><body><h2>Missing or invalid campaignid</h2></body></html>";
    exit;
}

# --- LTI 1.1 PARAMS ---
my $sis_user_id = $q->param('lis_person_sourcedid') // '';
my $name        = $q->param('lis_person_name_full') // '';
my $email       = $q->param('lis_person_contact_email_primary') // '';
# my $course_name = $q->param('context_title') // '';

unless ($sis_user_id && $email) {
    print "<html><body><h2>Missing user info in LTI request</h2></body></html>";
    exit;
}


# --- FETCH COURSE_COMPLETION_TOOL RECORD ---
# --- ORACLE INSTANTCLIENT ENVIRONMENT VARIABLES ---
$ENV{ORACLE_HOME} = '/usr/local/lib/instantclient';      # Update with your actual path
$ENV{TNS_ADMIN} = '/usr/local/lib/instantclient'; # Optional, if you have a tnsnames.ora

# --- ORACLE DB CONNECTION ---
my $dbh;
if($inst eq 'test') {
    $dbh = Common::connectLMSTEST();
} else {
    $dbh = Common::connectLMSPRO();
    # $dbh = Common::connectLMSPRO();
}

unless ($dbh) {
    print "<html><body><h2>Database connection failed</h2></body></html>";
    exit;
}


$dbh->{LongReadLen} = 65536; # Set before prepare/execute
$dbh->{LongTruncOk} = 1;
$dbh->{FetchHashKeyName} = 'NAME_lc'; # Use lowercase keys for consistency
my $tool_sth = $dbh->prepare(q{
    SELECT campaignid, learner_email_msg, CAMPAIGN_NAME, learner_html_response, print_certificate_ind
    FROM COURSE_COMPLETION_TOOL
    WHERE campaignid = ?
});
$tool_sth->execute($campaignid);
my $tool_row = $tool_sth->fetchrow_hashref;
unless ($tool_row) {
    print "<html><body><h2>No campaign found</h2></body></html>";
    $dbh->disconnect;
    exit;
}
my $campaign_name = $tool_row->{campaign_name};

# --- FETCH SPONSORS ---
my $sponsor_sth = $dbh->prepare(q{
    SELECT campaignid, sponsor_email, sponsor_email_msg
    FROM COURSE_COMPLETION_SPONSOR
    WHERE campaignid = ?
});
$sponsor_sth->execute($campaignid);
my @sponsors;
while (my $row = $sponsor_sth->fetchrow_hashref) {
    push @sponsors, $row;
}

# --- CERTIFICATE LOGIC ---
my $certificate = {};
my $cert_row;
my $cert_sth;
my $insert_sth;
if ($tool_row->{print_certificate_ind} && $tool_row->{print_certificate_ind} eq 'Y') {
    $cert_sth = $dbh->prepare(q{
        SELECT TO_CHAR(date_earned, 'Month DD, YYYY') AS formatted_date_earned
        FROM COURSE_COMPLETION_CERTIFICATE
        WHERE campaignid = ? AND learner_usfid = ?
    });
    $cert_sth->execute($campaignid, $sis_user_id);
    $cert_row = $cert_sth->fetchrow_hashref;
    if ($cert_row) {
        $certificate->{date_earned} = $cert_row->{formatted_date_earned};
    } else {
        my $now = DateTime->now->strftime('%Y-%m-%d %H:%M:%S');
        my $now_print = DateTime->now->strftime('%B %d, %Y');
        $insert_sth = $dbh->prepare(q{
            INSERT INTO COURSE_COMPLETION_CERTIFICATE (campaignid, learner_usfid, date_earned)
            VALUES (?, ?, TO_DATE(?, 'YYYY-MM-DD HH24:MI:SS'))
        });
        $insert_sth->execute($campaignid, $sis_user_id, $now);
        $dbh->commit;
        $certificate->{date_earned} = $now_print;
    }
}

# learner_email_msg, learner_html_response, sponsor_email_msg can contain substitution variables
# like {{LEARNER_NAME}}, {{LEARNER_EMAIL}}, {{LEARNER_USFID}},  {{CAMPAIGN_NAME}}, {{CERTIFICATE_DATE}}. to personalize messages
# --- SUBSTITUTE VARIABLES IN learner_html_response ---
for my $field (qw(learner_html_response learner_email_msg)) {
    next unless defined $tool_row->{$field};
    $tool_row->{$field} =~ s/\{\{LEARNER_NAME\}\}/$name/g;
    $tool_row->{$field} =~ s/\{\{LEARNER_EMAIL\}\}/$email/g;
    $tool_row->{$field} =~ s/\{\{LEARNER_USFID\}\}/$sis_user_id/g;
    $tool_row->{$field} =~ s/\{\{CAMPAIGN_NAME\}\}/$campaign_name/g;
    $tool_row->{$field} =~ s/\{\{CERTIFICATE_DATE\}\}/$certificate->{date_earned} || ''/ge;
}


# sub send_html_email {
#     my ($to, $from, $subject, $body) = @_;
send_html_email($email, $email, "$campaign_name Course Completion Notification", $tool_row->{learner_email_msg});
# Debug, send also TO glparker@usf.edu
send_html_email("glparker\@usf.edu", $email, "$campaign_name Course Completion Notification", $tool_row->{learner_email_msg});

if (@sponsors) {
    foreach my $s (@sponsors) {
        $s->{sponsor_email_msg} =~ s/\{\{LEARNER_NAME\}\}/$name/g;
        $s->{sponsor_email_msg} =~ s/\{\{LEARNER_EMAIL\}\}/$email/g;
        $s->{sponsor_email_msg} =~ s/\{\{LEARNER_USFID\}\}/$sis_user_id/g;
        $s->{sponsor_email_msg} =~ s/\{\{CAMPAIGN_NAME\}\}/$campaign_name/g;
        $s->{sponsor_email_msg} =~ s/\{\{CERTIFICATE_DATE\}\}/$certificate->{date_earned} || ''/ge;
        send_html_email($s->{sponsor_email}, $s->{sponsor_email}, "$campaign_name Completion Notification for $name $sis_user_id", $s->{sponsor_email_msg});
    }
} else {
}


# --- BUILD HTML RESPONSE ---
print "<html><head>";
print "<title>Course Completion Tool</title>";
print "<link rel='stylesheet' type='text/css' href='/css/cct_style.css'>"; # Assuming style.css is in the root /css directory

print qq|
<style>
#content-to-print {
    padding: 40px;
    width: 80%;
    margin-left: auto;
    margin-right: auto;
}
</style>
<script src="https://cdnjs.cloudflare.com/ajax/libs/jspdf/2.5.1/jspdf.umd.min.js"></script>
<script>
document.addEventListener('DOMContentLoaded', function() {
    document.getElementById('printPdfBtn').addEventListener('click', function() {
        import('https://cdn.jsdelivr.net/npm/html2canvas\@1.4.1/dist/html2canvas.min.js').then(() => {
            const { jsPDF } = window.jspdf;
            html2canvas(document.getElementById('content-to-print')).then(function(canvas) {
                const imgData = canvas.toDataURL('image/png');
                console.log('Canvas Width:', canvas.width, 'Canvas Height:', canvas.height);
                const pdf = new jsPDF({
                    orientation: "landscape",
                    unit: "in",
                    format: [canvas.width, canvas.height]
                });
                const pageWidth = pdf.internal.pageSize.getWidth();
                const pageHeight = pdf.internal.pageSize.getHeight();
                console.log('Page Width:', pageWidth, 'Page Height:', pageHeight);
                const imgWidth = pageWidth;
                const imgHeight = canvas.height * imgWidth / canvas.width;
                pdf.addImage(imgData, 'PNG', 0, 0, imgWidth, imgHeight);
                pdf.save('${campaign_name}_Certificate_${name}_${sis_user_id}.pdf');
            });
        });
    });
});
</script>
|;

print "</head><body>";
print qq|
<button class="noprint" id="printPdfBtn">Download as PDF</button>
|;
print "<div id='content-to-print'>";
print "<div class='frame'>";
print "$tool_row->{learner_html_response}";
print "<div><br/>University of South Florida</div>";
print "</div>"; # Close frame div
print "</div>"; # Close content-to-print div

if($debug){
    print "<h1>-------------- Debugging --------- </h1>";

    print "<h1>Course Completion Tool</h1>";

    print "<h2>Campaign ID: $tool_row->{campaignid}</h2>";
    print "<p><b>Learner Name:</b> $name<br>";
    print "<b>Learner Email:</b> $email<br>";
    print "<b>Learner SIS User ID:</b> $sis_user_id</p>";
    print "<h2>Campaign Name: $campaign_name</h2>";

    print "<h3>Learner Email Message</h3>";
    print "<pre>$tool_row->{learner_email_msg}</pre>";


    use Data::Dumper;
    print "<h3>Debug: cert_row</h3>";
    print "<pre>" . Dumper($cert_row) . "</pre>";

    print "<h3>Sponsors</h3>";
    if (@sponsors) {
        print "<ul>";
        foreach my $s (@sponsors) {
            print "<li><b>Email:</b> $s->{sponsor_email}<br>";
            $s->{sponsor_email_msg} =~ s/\{\{LEARNER_NAME\}\}/$name/g;
            $s->{sponsor_email_msg} =~ s/\{\{LEARNER_EMAIL\}\}/$email/g;
            $s->{sponsor_email_msg} =~ s/\{\{LEARNER_USFID\}\}/$sis_user_id/g;
            $s->{sponsor_email_msg} =~ s/\{\{CAMPAIGN_NAME\}\}/$campaign_name/g;
            $s->{sponsor_email_msg} =~ s/\{\{CERTIFICATE_DATE\}\}/$certificate->{date_earned} || ''/ge;
            print "<b>Message:</b> $s->{sponsor_email_msg}</li>";

        }
        print "</ul>";
    } else {
        print "<p>No sponsors found.</p>";
    }

    if ($tool_row->{print_certificate_ind} && $tool_row->{print_certificate_ind} eq 'Y') {
        print "<h3>Certificate</h3>";
        print "<p>Certificate earned on: $certificate->{date_earned}</p>";
    }
}

print "</body></html>";

# --- CLEANUP ---
$tool_sth->finish if $tool_sth;
$sponsor_sth->finish if $sponsor_sth;
$cert_sth->finish if defined $cert_sth;
$insert_sth->finish;
$dbh->disconnect;

exit 0;





# --- SEND HTML EMAIL FUNCTION ---
sub send_html_email {
    my ($to, $from, $subject, $body) = @_;
    use Email::Sender::Simple qw(sendmail);
    use Email::Sender::Transport::SMTP;
    use Email::MIME;

    my $email = Email::MIME->create(
        header_str => [
            From    => $from, # Change as appropriate
            To      => $to,
            Subject => $subject,
        ],
        attributes => {
            content_type => 'text/html',
            charset      => 'UTF-8',
            encoding     => 'quoted-printable',
        },
        body_str => $body,
    );

    my $transport = Email::Sender::Transport::SMTP->new({
        host => 'localhost', # Change as appropriate
        port => 25,
    });

    sendmail($email, { transport => $transport });
}

