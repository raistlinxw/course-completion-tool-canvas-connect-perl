-- DDL for LMSPRO schema
DROP TABLE COURSE_COMPLETION_CERTIFICATE CASCADE CONSTRAINTS;
DROP TABLE COURSE_COMPLETION_SPONSOR CASCADE CONSTRAINTS;
DROP TABLE COURSE_COMPLETION_TOOL CASCADE CONSTRAINTS;

-- Table: COURSE_COMPLETION_TOOL
-- This table stores the configuration for course completion campaigns
-- LEARNER_EMAIL_MSG & LEARNER_HTML_RESPONSE can contain substitution variables
-- {{LEARNER_NAME}}, {{LEARNER_EMAIL}}, {{LEARNER_USFID}},  {{CAMPAIGN_NAME}}, {{CERTIFICATE_DATE}}. to personalize messages
CREATE TABLE COURSE_COMPLETION_TOOL (
    CAMPAIGNID            VARCHAR2(50) PRIMARY KEY,
    LEARNER_EMAIL_MSG     CLOB,
    LEARNER_HTML_RESPONSE CLOB,
    CAMPAIGN_NAME           VARCHAR2(255),
    PRINT_CERTIFICATE_IND CHAR(1) CHECK (PRINT_CERTIFICATE_IND IN ('Y', 'N'))
);

-- Table: COURSE_COMPLETION_SPONSOR
-- SPONSOR_EMAIL_MSG can contain substitution variables
-- learner_email_msg, learner_html_response, sponsor_email_msg can contain substitution variables
-- {{LEARNER_NAME}}, {{LEARNER_EMAIL}}, {{LEARNER_USFID}},  {{CAMPAIGN_NAME}}, {{CERTIFICATE_DATE}}. to personalize messages
CREATE TABLE COURSE_COMPLETION_SPONSOR (
    CAMPAIGNID      VARCHAR2(50),
    SPONSOR_EMAIL   VARCHAR2(255),
    SPONSOR_EMAIL_MSG VARCHAR2(4000),
    CONSTRAINT PK_COURSE_COMPLETION_SPONSOR PRIMARY KEY (CAMPAIGNID, SPONSOR_EMAIL),
    CONSTRAINT FK_CCS_CAMPAIGNID FOREIGN KEY (CAMPAIGNID)
        REFERENCES COURSE_COMPLETION_TOOL (CAMPAIGNID)
);

-- Table: COURSE_COMPLETION_CERTIFICATE
CREATE TABLE COURSE_COMPLETION_CERTIFICATE (
    CAMPAIGNID    VARCHAR2(50),
    LEARNER_USFID VARCHAR2(50),
    DATE_EARNED   DATE DEFAULT SYSDATE,
    CONSTRAINT PK_CC_CERTIFICATE PRIMARY KEY (CAMPAIGNID, LEARNER_USFID),
    CONSTRAINT FK_CCC_CAMPAIGNID FOREIGN KEY (CAMPAIGNID)
        REFERENCES COURSE_COMPLETION_TOOL (CAMPAIGNID)
);



-- Example: Insert CLOB data using SQL*Plus

-- 1. Use a bind variable for the CLOB
VARIABLE email_data CLOB
VARIABLE html_data CLOB

-- 2. Populate the bind variable with your CLOB text
-- To include single quotes in your CLOB text, double them up: ' becomes ''
BEGIN
    :email_data := 'This is a EMAIL text with  for {{LEARNER_NAME}} a single quote: ''example''. Replace as needed.';
END;
/

BEGIN
    :html_data := '
  <h1>Certificate of Completion</h1>
  <h2>This certifies that</h2>
  <div class="name">{{LEARNER_NAME}}</div>
  <div class="course">has successfully completed the course <br><strong>{{CAMPAIGN_NAME}}</strong></div>
  <div class="date">Date Earned: {{CERTIFICATE_DATE}}</div>
';
END;
/

delete from COURSE_COMPLETION_CERTIFICATE where CAMPAIGNID = 'mlp';
delete from COURSE_COMPLETION_SPONSOR where CAMPAIGNID = 'mlp';
delete from COURSE_COMPLETION_TOOL where CAMPAIGNID = 'mlp';
commit;

-- 3. Insert using the bind variables
INSERT INTO COURSE_COMPLETION_TOOL (
    CAMPAIGNID, LEARNER_EMAIL_MSG, LEARNER_HTML_RESPONSE, PRINT_CERTIFICATE_IND, CAMPAIGN_NAME
) VALUES (
    'mlp', :email_data, :html_data, 'Y', 'My Little Pony Course Completion Campaign'
);

-- Multiple Sponsors can be added to the same campaign, each with their own email message
INSERT INTO COURSE_COMPLETION_SPONSOR (
    CAMPAIGNID, SPONSOR_EMAIL, SPONSOR_EMAIL_MSG
) VALUES (
    'mlp', 'glparker@usf.edu', 'Thank <strong><em>you for sponsoring</em></strong> this campaign  .
    {{LEARNER_NAME}} was here and completed the course on {{CERTIFICATE_DATE}}.'
);

INSERT INTO COURSE_COMPLETION_SPONSOR (
    CAMPAIGNID, SPONSOR_EMAIL, SPONSOR_EMAIL_MSG
) VALUES (
    'mlp', 'raistlinxw@gmail.com', 'Thank <strong><em>you for sponsoring</em></strong> this campaign.'
);


commit;
-- 4. Clean up the bind variables
undefine email_data
undefine html_data

-- In Canvas, add an External Tool to a Course Module, find the USF Course Completion Tool, and use the Campaign ID 'mlp' to test the campaign.
-- https://decade.it.usf.edu/cgi-bin/cct/coursecompletion.pl?campaignid=mlp
-- Update the External Tool Page Name as well to indicate to Click this to get their Certificate
-- Uncheck the box to load in a new window, so it opens in the same window.
-- Publish the Module Item, and then click on the link to test the campaign.