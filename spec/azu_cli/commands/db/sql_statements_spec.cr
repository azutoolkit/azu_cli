require "../../../spec_helper"

describe AzuCLI::Commands::SqlStatements do
  it "splits on the semicolons that end a statement, and on no other" do
    sql = <<-SQL
      -- a comment; with a semicolon
      CREATE TABLE `a;b` (note TEXT DEFAULT 'x;''y', "q;" INT); # another; one
      /* and; this */ INSERT INTO t VALUES ('it\\'s; fine', 5--1);
      SELECT 1
      SQL
    AzuCLI::Commands::SqlStatements.split(sql).should eq [
      %q(CREATE TABLE `a;b` (note TEXT DEFAULT 'x;''y', "q;" INT)),
      %q(INSERT INTO t VALUES ('it\'s; fine', 5--1)),
      "SELECT 1",
    ]
  end

  it "keeps a trigger whole between DELIMITER lines, and MySQL's conditional comments" do
    sql = "/*!40101 SET NAMES utf8 */;\nDELIMITER ;;\nCREATE TRIGGER t BEFORE INSERT ON a FOR EACH ROW BEGIN SET @x = 1; SET @y = 2; END ;;\nDELIMITER ;\nSELECT 'é';\n"
    AzuCLI::Commands::SqlStatements.split(sql).should eq [
      "/*!40101 SET NAMES utf8 */",
      "CREATE TRIGGER t BEFORE INSERT ON a FOR EACH ROW BEGIN SET @x = 1; SET @y = 2; END",
      "SELECT 'é'",
    ]
  end
end
