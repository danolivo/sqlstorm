
WITH RECURSIVE UserVoteAgg AS (
    SELECT U.Id AS UserId,
        SUM(CASE WHEN V.VoteTypeId = 2 THEN 1 WHEN V.VoteTypeId = 3 THEN -1 ELSE 0 END) AS VoteScore
    FROM Users U LEFT JOIN Votes V ON U.Id = V.UserId
    GROUP BY U.Id
),
UserVotes AS (
    SELECT UserId, VoteScore, 1 AS Level FROM UserVoteAgg
    UNION ALL
    SELECT A.UserId, UV.VoteScore + A.VoteScore, UV.Level + 1
    FROM UserVoteAgg A JOIN UserVotes UV ON UV.UserId = A.UserId
    WHERE UV.Level < 3
),
PostDetails AS (
    
    SELECT 
        P.Id AS PostId,
        P.Title,
        P.Score,
        P.ViewCount,
        P.CreationDate,
        COALESCE(COUNT(C.Id), 0) AS CommentCount,
        COALESCE(SUM(V.BountyAmount), 0) AS TotalBounty 
    FROM 
        Posts P
    LEFT JOIN 
        Comments C ON P.Id = C.PostId
    LEFT JOIN 
        Votes V ON P.Id = V.PostId AND V.VoteTypeId IN (8, 9)  
    GROUP BY 
        P.Id, P.Title, P.Score, P.ViewCount, P.CreationDate
),
TopPosts AS (
    
    SELECT 
        PD.PostId,
        PD.Title,
        PD.Score,
        PD.ViewCount,
        PD.CommentCount,
        PD.TotalBounty,
        UV.VoteScore AS UserVoteScore
    FROM 
        PostDetails PD
    INNER JOIN 
        UserVotes UV ON UV.UserId = (SELECT U.Id FROM Users U ORDER BY U.Reputation DESC LIMIT 1)  
    WHERE 
        PD.ViewCount > 1000 
    ORDER BY 
        PD.Score DESC
    LIMIT 5
)
SELECT 
    T.Title,
    T.Score,
    T.ViewCount,
    T.CommentCount,
    T.TotalBounty,
    CASE 
        WHEN T.UserVoteScore > 0 THEN 'Positive Feedback' 
        WHEN T.UserVoteScore < 0 THEN 'Negative Feedback'
        ELSE 'Neutral Feedback'
    END AS VoteFeedback
FROM 
    TopPosts T
LEFT JOIN 
    PostHistory PH ON T.PostId = PH.PostId
WHERE 
    PH.CreationDate = (SELECT MAX(CreationDate) FROM PostHistory WHERE PostId = T.PostId)  
ORDER BY 
    T.UserVoteScore DESC;
